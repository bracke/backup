with Ada.Containers;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Streams;
with Ada.Streams.Stream_IO;

with Http_Client.Crypto;

with Backup.Metadata;
with Backup.Paths;

package body Backup.Deltas is
   use Ada.Strings.Unbounded;
   use Ada.Streams;
   use Interfaces;
   use type Ada.Containers.Count_Type;
   use type Ada.Directories.File_Kind;
   use type Backup.Encryption.Envelope_Status;
   use type Backup.Encryption.Password_Source_Kind;
   use type Backup.Paths.Validation_Status;
   use type Backup.Scanner.Entry_Kind;
   use type Backup.Verify.Entry_Kind;
   use type Backup.Verify.Verify_Status;
   use type Backup.Zip.Write_Result;

   Format_Line : constant String := "backup-delta-v1";
   --  Adds copies and digests, and indexes of full archives.
   Format_Line_2 : constant String := "backup-delta-v2";

   Malformed : exception;

   package Raw_Layers is
      type Raw_Layer is record
         Path    : Unbounded_String;
         Status  : Read_Status := Read_Full;
         Index   : Delta_Index;
         Entries : Entry_Maps.Map;
      end record;

      package Vectors is new Ada.Containers.Indefinite_Vectors
        (Index_Type   => Positive,
         Element_Type => Raw_Layer);
   end Raw_Layers;

   --  The archive in a chain, and the entry in it, that holds some content.
   type Content_Place is record
      Layer     : Positive;
      Stored_As : Unbounded_String;
   end record;

   package Place_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Content_Place);

   --  The entry for a copied file: its own name and metadata, and the content
   --  and position of the entry that stores it.
   function As_Copy
     (Path    : String;
      Copy    : Copied_File;
      Content : Backup.Verify.Verified_Entry) return Backup.Verify.Verified_Entry is
     ((Content with delta
         Archive_Path   => To_Unbounded_String (Path),
         Dos_Time       => Copy.Metadata.Dos_Time,
         Dos_Date       => Copy.Metadata.Dos_Date,
         External_Attrs => Copy.Metadata.External_Attrs,
         Has_Owner      => Copy.Metadata.Has_Owner,
         Owner_UID      => Copy.Metadata.Owner_UID,
         Owner_GID      => Copy.Metadata.Owner_GID,
         Xattr_Blob     => Copy.Metadata.Xattr_Blob,
         Hard_Link      => Copy.Hard_Link,
         Modified       => Copy.Metadata.Modified));

   function Decimal (Value : Unsigned_64) return String is
      Image : constant String := Value'Image;
   begin
      return Image (Image'First + 1 .. Image'Last);
   end Decimal;

   function Parse_Decimal (Text : String) return Unsigned_64 is
   begin
      if Text = "" or else Text'Length > 19
        or else (for some Ch of Text => Ch not in '0' .. '9')
      then
         raise Malformed with "bad number";
      end if;
      return Unsigned_64'Value (Text);
   end Parse_Decimal;

   Hex : constant String := "0123456789ABCDEF";

   --  One path per line, so only control characters and '%' need escaping.
   function Escape (Text : String) return String is
      Result : Unbounded_String;
      Code   : Natural;
   begin
      for Ch of Text loop
         Code := Character'Pos (Ch);
         if Ch = '%' or else Code < 32 or else Code = 127 then
            Append (Result, '%' & Hex (Code / 16 + 1) & Hex (Code mod 16 + 1));
         else
            Append (Result, Ch);
         end if;
      end loop;
      return To_String (Result);
   end Escape;

   function Unescape (Text : String) return String is
      function Nibble (Ch : Character) return Natural is
        (case Ch is
            when '0' .. '9' => Character'Pos (Ch) - Character'Pos ('0'),
            when 'A' .. 'F' => Character'Pos (Ch) - Character'Pos ('A') + 10,
            when others     => raise Malformed with "bad escape");

      Result : Unbounded_String;
      Pos    : Positive := Text'First;
   begin
      while Pos <= Text'Last loop
         if Text (Pos) = '%' then
            if Pos + 2 > Text'Last then
               raise Malformed with "bad escape";
            end if;
            Append
              (Result,
               Character'Val (Nibble (Text (Pos + 1)) * 16 + Nibble (Text (Pos + 2))));
            Pos := Pos + 3;
         else
            Append (Result, Text (Pos));
            Pos := Pos + 1;
         end if;
      end loop;
      return To_String (Result);
   end Unescape;

   function Is_Plain_File_Name (Name : String) return Boolean is
     (Name not in "" | "." | ".."
      and then (for all Ch of Name => Ch not in '/' | '\' | ':' | ASCII.NUL));

   function Image (Index : Delta_Index) return Unbounded_String is
      Result : Unbounded_String;

      procedure Line (Text : String) is
      begin
         Append (Result, Text & ASCII.LF);
      end Line;
   begin
      if Index.Parent_Name = "" then
         Line (Format_Line_2);
         Line ("no-parent");
      else
         Line (if Index.Copies.Is_Empty and then Index.Digests.Is_Empty then Format_Line else Format_Line_2);
         Line ("parent " & Escape (To_String (Index.Parent_Name)));
         Line ("parent-size " & Decimal (Index.Parent_Size));
         Line ("parent-sha256 " & To_String (Index.Parent_SHA256));
         Line ("depth " & Decimal (Unsigned_64 (Index.Depth)));
      end if;
      for Path of Index.Stored loop
         Line ("stored " & Escape (Path));
      end loop;
      for Path of Index.Inherited loop
         Line ("inherited " & Escape (Path));
      end loop;
      for Position in Index.Digests.Iterate loop
         Line ("digest " & Text_Maps.Element (Position) & ' ' & Escape (Text_Maps.Key (Position)));
      end loop;
      for Position in Index.Copies.Iterate loop
         declare
            Item : Copied_File renames Index.Copies.Constant_Reference (Position);
            Meta : Backup.Zip.File_Metadata renames Item.Metadata;
         begin
            Line ("copy " & Escape (Copy_Maps.Key (Position)));
            Line ((if Item.From_Parent then "from-parent " else "from-stored ") & Escape (To_String (Item.Source)));
            Line ("content " & Decimal (Unsigned_64 (Item.Crc32)) & ' ' & Decimal (Item.Size));
            Line ("metadata " & Decimal (Unsigned_64 (Meta.Dos_Time)) & ' ' & Decimal (Unsigned_64 (Meta.Dos_Date))
                  & ' ' & Decimal (Unsigned_64 (Meta.External_Attrs)) & (if Meta.Has_Owner then " 1 " else " 0 ")
                  & Decimal (Unsigned_64 (Meta.Owner_UID)) & ' ' & Decimal (Unsigned_64 (Meta.Owner_GID))
                  & ' ' & Decimal (Meta.Modified));
            Line ("xattrs=" & Escape (To_String (Meta.Xattr_Blob)));
            Line ("link=" & Escape (To_String (Item.Hard_Link)));
         end;
      end loop;
      Line ("end");
      return Result;
   end Image;

   --  Raises Malformed unless Text is exactly what Image writes.
   function Parse (Text : String) return Delta_Index is
      Result    : Delta_Index;
      Pos       : Positive := Text'First;
      Extended  : Boolean;

      function Next_Line return String is
         First : constant Positive := Pos;
      begin
         while Pos <= Text'Last and then Text (Pos) /= ASCII.LF loop
            Pos := Pos + 1;
         end loop;
         if Pos > Text'Last then
            raise Malformed with "truncated index";
         end if;
         Pos := Pos + 1;
         return Text (First .. Pos - 2);
      end Next_Line;

      function Has_Key (Line, Key : String; Separator : Character := ' ') return Boolean is
        (Line'Length > Key'Length
         and then Line (Line'First .. Line'First + Key'Length) = Key & Separator);

      function Value (Line, Key : String; Separator : Character := ' ') return String is
        (if Has_Key (Line, Key, Separator) then Line (Line'First + Key'Length + 1 .. Line'Last)
         else raise Malformed with "expected " & Key);

      --  The numbers of a line, separated by single blanks.
      type Number_Array is array (Positive range <>) of Unsigned_64;
      function Numbers (Line : String; Count : Positive) return Number_Array is
         Result : Number_Array (1 .. Count);
         First  : Positive := Line'First;
         Last   : Natural;
      begin
         for I in Result'Range loop
            Last := First - 1;
            while Last < Line'Last and then Line (Last + 1) /= ' ' loop
               Last := Last + 1;
            end loop;
            Result (I) := Parse_Decimal (Line (First .. Last));
            if (I = Count) /= (Last = Line'Last) then
               raise Malformed with "bad number list";
            end if;
            First := Last + 2;
         end loop;
         return Result;
      end Numbers;

      function Bounded (Value, Limit : Unsigned_64) return Unsigned_64 is
        (if Value <= Limit then Value else raise Malformed with "number out of range");

      function Checked_Path (Path : String) return String is
         Checked : Backup.Paths.Archive_Path;
      begin
         if Backup.Paths.Make_Archive_Path (Path, Checked) /= Backup.Paths.Valid
           or else Backup.Paths.To_String (Checked) /= Path
         then
            raise Malformed with "bad path";
         end if;
         return Path;
      end Checked_Path;

      function New_Path (Path : String) return String is
      begin
         if Result.Stored.Contains (Path) or else Result.Inherited.Contains (Path)
           or else Result.Copies.Contains (Path)
         then
            raise Malformed with "repeated path";
         end if;
         return Checked_Path (Path);
      end New_Path;

      function Is_Digest (Text : String) return Boolean is
        (Text'Length = 64 and then (for all Ch of Text => Ch in '0' .. '9' | 'a' .. 'f'));

      procedure Add_Digest (Line : String) is
      begin
         if Line'Length < 66 or else Line (Line'First + 64) /= ' '
           or else not Is_Digest (Line (Line'First .. Line'First + 63))
         then
            raise Malformed with "bad digest";
         end if;
         declare
            Path : constant String := Unescape (Line (Line'First + 65 .. Line'Last));
         begin
            if not Result.Stored.Contains (Path) or else Result.Digests.Contains (Path) then
               raise Malformed with "digest without a stored file";
            end if;
            Result.Digests.Insert (Path, Line (Line'First .. Line'First + 63));
         end;
      end Add_Digest;

      procedure Add_Copy (Path : String) is
         Item   : Copied_File;
         Source : constant String := Next_Line;
      begin
         Item.From_Parent := Has_Key (Source, "from-parent");
         Item.Source := To_Unbounded_String
           (Checked_Path (Unescape (Value (Source, (if Item.From_Parent then "from-parent" else "from-stored")))));
         if (Item.From_Parent and then Result.Parent_Name = "")
           or else (not Item.From_Parent and then not Result.Stored.Contains (To_String (Item.Source)))
         then
            raise Malformed with "copy without a source";
         end if;
         declare
            Content : constant Number_Array := Numbers (Value (Next_Line, "content"), 2);
            Meta    : constant Number_Array := Numbers (Value (Next_Line, "metadata"), 7);
         begin
            Item.Crc32 := Unsigned_32 (Bounded (Content (1), Unsigned_64 (Unsigned_32'Last)));
            Item.Size := Content (2);
            Item.Metadata :=
              (Dos_Time       => Unsigned_16 (Bounded (Meta (1), Unsigned_64 (Unsigned_16'Last))),
               Dos_Date       => Unsigned_16 (Bounded (Meta (2), Unsigned_64 (Unsigned_16'Last))),
               External_Attrs => Unsigned_32 (Bounded (Meta (3), Unsigned_64 (Unsigned_32'Last))),
               Has_Owner      => Bounded (Meta (4), 1) = 1,
               Owner_UID      => Unsigned_32 (Bounded (Meta (5), Unsigned_64 (Unsigned_32'Last))),
               Owner_GID      => Unsigned_32 (Bounded (Meta (6), Unsigned_64 (Unsigned_32'Last))),
               Xattr_Blob     => To_Unbounded_String (Unescape (Value (Next_Line, "xattrs", '='))),
               Modified       => Meta (7));
         end;
         Item.Hard_Link := To_Unbounded_String (Unescape (Value (Next_Line, "link", '=')));
         Result.Copies.Insert (Path, Item);
      end Add_Copy;
   begin
      Result.Present := True;
      declare
         Format : constant String := Next_Line;
      begin
         Extended := Format = Format_Line_2;
         if not Extended and then Format /= Format_Line then
            raise Malformed with "unknown format; it may need a newer version of backup";
         end if;
      end;
      declare
         First : constant String := Next_Line;
      begin
         if not Extended or else First /= "no-parent" then
            Result.Parent_Name := To_Unbounded_String (Unescape (Value (First, "parent")));
            Result.Parent_Size := Parse_Decimal (Value (Next_Line, "parent-size"));
            Result.Parent_SHA256 := To_Unbounded_String (Value (Next_Line, "parent-sha256"));
            declare
               Depth : constant Unsigned_64 := Parse_Decimal (Value (Next_Line, "depth"));
            begin
               if Depth not in 2 .. Unsigned_64 (Positive'Last) then
                  raise Malformed with "bad depth";
               end if;
               Result.Depth := Positive (Depth);
            end;
            if not Is_Plain_File_Name (To_String (Result.Parent_Name))
              or else not Is_Digest (To_String (Result.Parent_SHA256))
            then
               raise Malformed with "bad parent";
            end if;
         end if;
      end;

      loop
         declare
            Line : constant String := Next_Line;
         begin
            exit when Line = "end";
            if Has_Key (Line, "stored") then
               Result.Stored.Insert (New_Path (Unescape (Value (Line, "stored"))));
            elsif Extended and then Has_Key (Line, "digest") then
               Add_Digest (Value (Line, "digest"));
            elsif Extended and then Has_Key (Line, "copy") then
               Add_Copy (New_Path (Unescape (Value (Line, "copy"))));
            elsif Result.Parent_Name /= "" then
               Result.Inherited.Insert (New_Path (Unescape (Value (Line, "inherited"))));
            else
               raise Malformed with "unexpected line";
            end if;
         end;
      end loop;
      if Pos /= Text'Last + 1 then
         raise Malformed with "trailing data";
      end if;
      return Result;
   end Parse;

   procedure Delete_If_Exists (Path : String) is
   begin
      if Ada.Directories.Exists (Path) then
         Ada.Directories.Delete_File (Path);
      end if;
   exception
      when others =>
         null;
   end Delete_If_Exists;

   function Unique_Temp_Path (Archive_Path : String) return String is
   begin
      for Counter in Natural range 0 .. 10_000 loop
         declare
            Candidate : constant String :=
              Archive_Path & ".delta-decrypted.zip."
              & Decimal (Unsigned_64 (Counter));
         begin
            if not Ada.Directories.Exists (Candidate) then
               return Candidate;
            end if;
         end;
      end loop;
      raise Program_Error with "no free temporary name beside " & Archive_Path;
   end Unique_Temp_Path;

   --  The index is the first entry and is stored, so it starts at offset 30 plus
   --  the name and extra fields. Raises Malformed for an unreadable index.
   function Read_Plain_Index
     (Zip_Path : String;
      Index    : out Delta_Index)
      return Read_Status
   is
      use Ada.Streams.Stream_IO;
      File : File_Type;

      procedure Get (Data : out Stream_Element_Array) is
         Last : Stream_Element_Offset;
      begin
         Read (File, Data, Last);
         if Last /= Data'Last then
            raise Malformed with "truncated index";
         end if;
      end Get;

      function To_Text (Data : Stream_Element_Array) return String is
         Result : String (1 .. Data'Length);
      begin
         for I in Result'Range loop
            Result (I) := Character'Val (Data (Data'First + Stream_Element_Offset (I - 1)));
         end loop;
         return Result;
      end To_Text;

      Header : Stream_Element_Array (0 .. 29);

      function U16 (At_Byte : Stream_Element_Offset) return Unsigned_32 is
        (Unsigned_32 (Header (At_Byte))
         or Shift_Left (Unsigned_32 (Header (At_Byte + 1)), 8));

      function U32 (At_Byte : Stream_Element_Offset) return Unsigned_32 is
        (U16 (At_Byte) or Shift_Left (U16 (At_Byte + 2), 16));

      function Read_Open_File return Read_Status is
      begin
         if Size (File) < Header'Length + Index_Path'Length then
            return Read_Full;
         end if;
         Get (Header);
         if U32 (0) /= 16#0403_4B50# or else U16 (26) /= Index_Path'Length then
            return Read_Full;
         end if;
         declare
            Name : Stream_Element_Array (1 .. Index_Path'Length);
         begin
            Get (Name);
            if To_Text (Name) /= Index_Path then
               return Read_Full;
            end if;
         end;
         --  No encryption or data descriptor, and stored.
         if (U16 (6) and 9) /= 0 or else U16 (8) /= 0 or else U32 (18) /= U32 (22)
           or else Ada.Streams.Stream_IO.Count (U32 (18)) > Size (File)
         then
            raise Malformed with "unexpected index encoding";
         end if;
         Set_Index
           (File, Header'Length + Index_Path'Length
            + Ada.Streams.Stream_IO.Count (U16 (28)) + 1);

         declare
            Text      : Unbounded_String;
            Remaining : Stream_Element_Offset := Stream_Element_Offset (U32 (18));
         begin
            while Remaining > 0 loop
               declare
                  Chunk : Stream_Element_Array
                    (1 .. Stream_Element_Offset'Min (Remaining, 16#4000#));
               begin
                  Get (Chunk);
                  Append (Text, To_Text (Chunk));
                  Remaining := Remaining - Chunk'Length;
               end;
            end loop;
            if Backup.Zip.Crc32_Of_Text (Text) /= U32 (14) then
               raise Malformed with "index checksum mismatch";
            end if;
            Index := Parse (To_String (Text));
         end;
         return (if Index.Parent_Name = "" then Read_Full else Read_Delta);
      end Read_Open_File;
   begin
      Index := (others => <>);
      Open (File, In_File, Zip_Path, Form => "shared=no");
      return Status : constant Read_Status := Read_Open_File do
         Close (File);
      end return;
   exception
      when others =>
         if Is_Open (File) then
            Close (File);
         end if;
         raise;
   end Read_Plain_Index;

   procedure Report_Index_Failure
     (Archive_Path : String;
      Error        : Ada.Exceptions.Exception_Occurrence;
      Diagnostic   : out Unbounded_String)
   is
   begin
      Diagnostic := To_Unbounded_String
        ("could not read the delta index of " & Archive_Path & ": "
         & Ada.Exceptions.Exception_Message (Error));
   end Report_Index_Failure;

   function Decrypt
     (Archive_Path : String;
      Password     : Backup.Encryption.Password_Source;
      Work_Path    : out Unbounded_String;
      Diagnostic   : out Unbounded_String)
      return Boolean
   is
      Status : Backup.Encryption.Envelope_Status;
   begin
      Work_Path := To_Unbounded_String (Unique_Temp_Path (Archive_Path));
      Status := Backup.Encryption.Decrypt_File
        (Archive_Path, To_String (Work_Path), Password, Diagnostic);
      if Status = Backup.Encryption.Envelope_Ok then
         return True;
      end if;
      Delete_If_Exists (To_String (Work_Path));
      if Length (Diagnostic) = 0 then
         Diagnostic := To_Unbounded_String (Backup.Encryption.Status_Text (Status));
      end if;
      Diagnostic := Archive_Path & ": " & Diagnostic;
      return False;
   end Decrypt;

   function Read_Index
     (Archive_Path : String;
      Password     : Backup.Encryption.Password_Source;
      Index        : out Delta_Index;
      Diagnostic   : out Unbounded_String)
      return Read_Status
   is
      Work_Path : Unbounded_String := To_Unbounded_String (Archive_Path);
      Temporary : Boolean := False;
   begin
      Index := (others => <>);
      Diagnostic := Null_Unbounded_String;
      if Backup.Encryption.Is_Encrypted (Archive_Path) then
         if not Backup.Encryption.Is_Delta_Envelope (Archive_Path) then
            return Read_Full;
         elsif not Decrypt (Archive_Path, Password, Work_Path, Diagnostic) then
            return Read_Failed;
         end if;
         Temporary := True;
      end if;

      return Status : constant Read_Status :=
        Read_Plain_Index (To_String (Work_Path), Index)
      do
         if Temporary then
            Delete_If_Exists (To_String (Work_Path));
         end if;
      end return;
   exception
      when Error : others =>
         if Temporary then
            Delete_If_Exists (To_String (Work_Path));
         end if;
         Report_Index_Failure (Archive_Path, Error, Diagnostic);
         return Read_Failed;
   end Read_Index;

   --  Verify one archive and collect its index and entries.
   function Load_Layer
     (Archive_Path : String;
      Password     : Backup.Encryption.Password_Source;
      Zip_Password : String;
      Result       : out Raw_Layers.Raw_Layer;
      Diagnostic   : out Unbounded_String)
      return Boolean
   is
      Work_Path : Unbounded_String := To_Unbounded_String (Archive_Path);
      Temporary : Boolean := False;

      function Load_Plain return Boolean is
         Report : Backup.Verify.Verification_Report;
         Status : Backup.Verify.Verify_Status;
      begin
         Status := Backup.Verify.Verify_Archive
           (To_String (Work_Path), Zip_Password, Report, Diagnostic);
         if Status /= Backup.Verify.Verify_Ok then
            if Length (Diagnostic) = 0 then
               Diagnostic := To_Unbounded_String (Backup.Verify.Status_Text (Status));
            end if;
            Diagnostic := Archive_Path & ": " & Diagnostic;
            return False;
         end if;

         Result.Status := Read_Plain_Index (To_String (Work_Path), Result.Index);
         for Item of Report.Entries loop
            if To_String (Item.Archive_Path) = Index_Path then
               if not Result.Index.Present then
                  raise Malformed with "the index is not the first entry";
               end if;
            elsif Item.Kind /= Backup.Verify.Entry_Manifest then
               Result.Entries.Insert (To_String (Item.Archive_Path), Item);
            end if;
         end loop;

         if Result.Index.Present
           and then
             (Result.Entries.Length /= Result.Index.Stored.Length
              or else (for some Path of Result.Index.Stored =>
                         not Result.Entries.Contains (Path)))
         then
            raise Malformed with "the index does not match the archive entries";
         end if;
         return True;
      end Load_Plain;
   begin
      Result := (Path => To_Unbounded_String (Archive_Path), others => <>);
      if Backup.Encryption.Is_Encrypted (Archive_Path) then
         if not Decrypt (Archive_Path, Password, Work_Path, Diagnostic) then
            return False;
         end if;
         Temporary := True;
      end if;

      return Ok : constant Boolean := Load_Plain do
         if Temporary then
            Delete_If_Exists (To_String (Work_Path));
         end if;
      end return;
   exception
      when Error : others =>
         if Temporary then
            Delete_If_Exists (To_String (Work_Path));
         end if;
         Report_Index_Failure (Archive_Path, Error, Diagnostic);
         return False;
   end Load_Layer;

   --  Find the recorded parent beside Child and check that it is the same file.
   function Locate_Parent
     (Child      : Raw_Layers.Raw_Layer;
      Parent     : out Unbounded_String;
      Diagnostic : out Unbounded_String)
      return Boolean
   is
      Name : constant String := To_String (Child.Index.Parent_Name);
      Path : constant String := Ada.Directories.Compose
        (Ada.Directories.Containing_Directory
           (Ada.Directories.Full_Name (To_String (Child.Path))), Name);
   begin
      Parent := To_Unbounded_String (Path);
      if not Ada.Directories.Exists (Path)
        or else Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
      then
         Diagnostic := "parent archive is missing: " & To_Unbounded_String (Path)
           & "; keep it in the same directory as " & Child.Path;
         return False;
      elsif Unsigned_64 (Ada.Directories.Size (Path)) /= Child.Index.Parent_Size
        or else Http_Client.Crypto.Digest_File_SHA256_Hex (Path)
          /= To_String (Child.Index.Parent_SHA256)
      then
         Diagnostic := "parent archive has changed since "
           & Child.Path & " was created: " & Path;
         return False;
      end if;
      return True;
   end Locate_Parent;

   function Load_Chain
     (Archive_Path : String;
      Password     : Backup.Encryption.Password_Source;
      Result       : out Chain;
      Diagnostic   : out Unbounded_String)
      return Boolean
   is
      Raw          : Raw_Layers.Vectors.Vector;
      Source       : Backup.Encryption.Password_Source := Password;
      Zip_Password : Unbounded_String;
      Current      : Unbounded_String := To_Unbounded_String (Archive_Path);
      Places       : Place_Maps.Map;
   begin
      Result := (others => <>);
      Diagnostic := Null_Unbounded_String;

      --  Resolve once, so a long chain does not prompt for every archive.
      if Password.Kind /= Backup.Encryption.Password_None then
         if Backup.Encryption.Resolve_Password (Password, Zip_Password, Diagnostic)
           /= Backup.Encryption.Envelope_Ok
         then
            return False;
         end if;
         Source := (Kind => Backup.Encryption.Password_Value, Value => Zip_Password);
      end if;

      loop
         declare
            Item : Raw_Layers.Raw_Layer;
         begin
            if not Load_Layer
              (To_String (Current), Source, To_String (Zip_Password), Item, Diagnostic)
            then
               return False;
            end if;
            --  The depth falls by one at each step, which also bounds the chain.
            if not Raw.Is_Empty
              and then Item.Index.Depth /= Raw.Last_Element.Index.Depth - 1
            then
               Diagnostic := "delta chain depth is inconsistent at " & Current;
               return False;
            end if;
            Raw.Append (Item);
            exit when Item.Status = Read_Full;
            if not Locate_Parent (Item, Current, Diagnostic) then
               return False;
            end if;
         end;
      end loop;

      for Number in reverse Raw.First_Index .. Raw.Last_Index loop
         declare
            Item        : Raw_Layers.Raw_Layer renames Raw.Constant_Reference (Number).Element.all;
            New_View    : Entry_Maps.Map := Item.Entries;
            New_Places  : Place_Maps.Map;
            New_Digests : Text_Maps.Map := Item.Index.Digests;
         begin
            for Position in Item.Entries.Iterate loop
               New_Places.Insert
                 (Entry_Maps.Key (Position), (Number, To_Unbounded_String (Entry_Maps.Key (Position))));
            end loop;
            for Path of Item.Index.Inherited loop
               if not Result.View.Contains (Path) then
                  Diagnostic := Item.Path
                    & " expects an entry that its parent does not have: " & Path;
                  return False;
               end if;
               New_View.Insert (Path, Result.View.Element (Path));
               New_Places.Insert (Path, Places.Element (Path));
               if Result.Digests.Contains (Path) then
                  New_Digests.Insert (Path, Result.Digests.Element (Path));
               end if;
            end loop;
            for Position in Item.Index.Copies.Iterate loop
               declare
                  Path    : constant String := Copy_Maps.Key (Position);
                  Copy    : constant Copied_File := Copy_Maps.Element (Position);
                  Source  : constant String := To_String (Copy.Source);
                  From    : Entry_Maps.Map renames
                    Entry_Maps.Map'(if Copy.From_Parent then Result.View else Item.Entries);
                  Content : Backup.Verify.Verified_Entry;
               begin
                  if From.Contains (Source) then
                     Content := From.Element (Source);
                  end if;
                  if Content.Archive_Path = ""
                    or else Content.Kind /= Backup.Verify.Entry_File
                    or else Content.Crc32 /= Copy.Crc32
                    or else Content.Uncompressed_Size /= Copy.Size
                  then
                     Diagnostic := Item.Path & " has no content for the copied file " & Path;
                     return False;
                  end if;
                  New_View.Insert (Path, As_Copy (Path, Copy, Content));
                  New_Places.Insert
                    (Path,
                     (if Copy.From_Parent then Places.Element (Source) else (Number, Copy.Source)));
                  if Copy.From_Parent and then Result.Digests.Contains (Source) then
                     New_Digests.Insert (Path, Result.Digests.Element (Source));
                  elsif not Copy.From_Parent and then Item.Index.Digests.Contains (Source) then
                     New_Digests.Insert (Path, Item.Index.Digests.Element (Source));
                  end if;
               end;
            end loop;
            Result.View := New_View;
            Result.Digests := New_Digests;
            Places := New_Places;
         end;
      end loop;

      for Item of Raw loop
         Result.Layers.Append (Layer'(Archive_Path => Item.Path, Targets => <>));
      end loop;
      for Position in Places.Iterate loop
         declare
            Place   : constant Content_Place := Place_Maps.Element (Position);
            Targets : Target_Maps.Map renames Result.Layers.Reference (Place.Layer).Targets;
            Where   : Target_Maps.Cursor;
            Is_New  : Boolean;
         begin
            Targets.Insert
              (To_String (Place.Stored_As), Backup.Verify.Entry_Vectors.Empty_Vector, Where, Is_New);
            Targets.Reference (Where).Append (Result.View.Element (Place_Maps.Key (Position)));
         end;
      end loop;
      return True;
   end Load_Chain;

   --  Places the scanned files for an archive with each content stored once.
   type Placement is record
      Kept   : Backup.Scanner.Entry_Vectors.Vector;
      --  Path that holds a content, by SHA-256.
      Here   : Text_Maps.Map;
      Parent : Text_Maps.Map;
   end record;

   --  Record Item in Index as a copy if its content is stored already. Otherwise
   --  keep it for the archive. Crc and Size are those of the file as just read.
   --  View is the backup of the parent. Its content must match them too: the file
   --  may have changed between the two reads, now or when the parent was made.
   --  Copied is False for an entry that the archive stores.
   function Place
     (State  : in out Placement;
      View   : Entry_Maps.Map;
      Index  : in out Delta_Index;
      Item   : Backup.Scanner.Discovered_Entry;
      Crc    : Unsigned_32;
      Size   : Unsigned_64;
      Copied : out Boolean) return Boolean
   is
      Path : constant String := Backup.Paths.To_String (Item.Archive_Path);
   begin
      Copied := False;
      if Item.Kind = Backup.Scanner.Entry_File and then Size > 0 then
         declare
            Digest : constant String :=
              Http_Client.Crypto.Digest_File_SHA256_Hex (Backup.Paths.To_String (Item.Source_Path));
         begin
            if Digest'Length /= 64 then
               return False;
            end if;
            Copied := State.Here.Contains (Digest)
              or else (State.Parent.Contains (Digest)
                       and then View.Element (State.Parent.Element (Digest)).Crc32 = Crc
                       and then View.Element (State.Parent.Element (Digest)).Uncompressed_Size = Size);
            if Copied then
               Index.Copies.Insert
                 (Path,
                  (Source      => To_Unbounded_String
                     (if State.Here.Contains (Digest) then State.Here.Element (Digest)
                      else State.Parent.Element (Digest)),
                   From_Parent => not State.Here.Contains (Digest),
                   Crc32       => Crc,
                   Size        => Size,
                   Metadata    => Backup.Zip.Read_File_Metadata (Item.Source_Path),
                   Hard_Link   => Item.Hard_Link));
               return True;
            end if;
            State.Here.Insert (Digest, Path);
            Index.Digests.Insert (Path, Digest);
         end;
      end if;
      Index.Stored.Insert (Path);
      State.Kept.Append (Item);
      return True;
   end Place;

   --  Read a scanned file. False when it cannot be read or changed since the scan.
   function Read_Source
     (Item       : Backup.Scanner.Discovered_Entry;
      Crc        : out Unsigned_32;
      Size       : out Unsigned_64;
      Diagnostic : out Unbounded_String) return Boolean
   is
      Path : constant String := Backup.Paths.To_String (Item.Archive_Path);
   begin
      Diagnostic := Null_Unbounded_String;
      Size := Item.Byte_Size;
      if Item.Kind = Backup.Scanner.Entry_Symlink then
         Crc := Backup.Zip.Crc32_Of_Text (Item.Link_Target);
      elsif Backup.Zip.Analyze_File (Item.Source_Path, Crc, Size) /= Backup.Zip.Write_Ok then
         Diagnostic := To_Unbounded_String ("could not read source file: " & Path);
      elsif Size /= Item.Byte_Size then
         Diagnostic := To_Unbounded_String ("source file changed while it was being read: " & Path);
      end if;
      return Length (Diagnostic) = 0;
   end Read_Source;

   function Select_Distinct
     (Entries    : in out Backup.Scanner.Entry_Vectors.Vector;
      Index      : out Delta_Index;
      Diagnostic : out Unbounded_String)
      return Boolean
   is
      State  : Placement;
      Crc    : Unsigned_32;
      Size   : Unsigned_64;
      Copied : Boolean;
   begin
      Index := (Present => True, others => <>);
      for Item of Entries loop
         if not Read_Source (Item, Crc, Size, Diagnostic) then
            return False;
         elsif not Place (State, Entry_Maps.Empty_Map, Index, Item, Crc, Size, Copied) then
            Diagnostic := To_Unbounded_String
              ("could not hash source file: " & Backup.Paths.To_String (Item.Archive_Path));
            return False;
         end if;
      end loop;
      Entries := State.Kept;
      return True;
   end Select_Distinct;

   function Expected_Content (Index : Delta_Index) return Backup.Zip.Content_Maps.Map is
      Result : Backup.Zip.Content_Maps.Map;
   begin
      for Item of Index.Copies loop
         if not Item.From_Parent then
            --  Copies of one source had the same digest. If their CRCs differ,
            --  a file changed in between, and no content can satisfy both.
            if Result.Contains (To_String (Item.Source))
              and then Backup.Zip."/="
                (Result.Element (To_String (Item.Source)), (Item.Crc32, Item.Size))
            then
               Result.Replace (To_String (Item.Source), (0, Unsigned_64'Last));
            else
               Result.Include (To_String (Item.Source), (Item.Crc32, Item.Size));
            end if;
         end if;
      end loop;
      return Result;
   end Expected_Content;

   procedure Append_Copies
     (Zip_Path : String;
      Entries  : in out Backup.Verify.Entry_Vectors.Vector)
   is
      Index  : Delta_Index;
      Status : constant Read_Status := Read_Plain_Index (Zip_Path, Index);
      pragma Unreferenced (Status);
   begin
      for Position in Index.Copies.Iterate loop
         declare
            Copy : constant Copied_File := Copy_Maps.Element (Position);
         begin
            Entries.Append
              (As_Copy
                 (Copy_Maps.Key (Position), Copy,
                  (Crc32 => Copy.Crc32, Uncompressed_Size => Copy.Size, others => <>)));
         end;
      end loop;
   end Append_Copies;

   function Select_Changes
     (Parent_Path : String;
      Output_Path : String;
      Password    : Backup.Encryption.Password_Source;
      Deduplicate : Boolean;
      Entries     : in out Backup.Scanner.Entry_Vectors.Vector;
      Plan        : out Backup.Incremental.Plan;
      Index       : out Delta_Index;
      Diagnostic  : out Unbounded_String)
      return Boolean
   is
      Parent : Chain;
      State  : Placement;
      Copied : Boolean;
      Number : Natural := 0;

      function Directory_Of (Path : String) return String is
        (Ada.Directories.Containing_Directory (Ada.Directories.Full_Name (Path)));

      function Unchanged
        (Item  : Backup.Scanner.Discovered_Entry;
         Crc   : Unsigned_32;
         Prior : Backup.Verify.Verified_Entry) return Boolean
      is
      begin
         if Item.Kind = Backup.Scanner.Entry_Symlink then
            return Prior.Kind = Backup.Verify.Entry_Symlink
              and then Prior.Link_Target = Item.Link_Target;
         end if;
         if Prior.Kind /= Backup.Verify.Entry_File
           or else Prior.Uncompressed_Size /= Item.Byte_Size
           or else Prior.Crc32 /= Crc
           or else Prior.Hard_Link /= Item.Hard_Link
         then
            return False;
         end if;
         declare
            Now : constant Backup.Zip.File_Metadata :=
              Backup.Zip.Read_File_Metadata (Item.Source_Path);
         begin
            return Prior.Dos_Time = Now.Dos_Time
              and then Prior.Dos_Date = Now.Dos_Date
              and then Prior.External_Attrs = Now.External_Attrs
              and then Prior.Has_Owner = Now.Has_Owner
              and then Prior.Owner_UID = Now.Owner_UID
              and then Prior.Owner_GID = Now.Owner_GID
              and then Prior.Xattr_Blob = Now.Xattr_Blob;
         end;
      end Unchanged;
   begin
      Plan := (Strategy => Backup.Incremental.Delta_Archive, others => <>);
      Index := (Present => True, others => <>);
      Diagnostic := Null_Unbounded_String;

      if Directory_Of (Parent_Path) /= Directory_Of (Output_Path) then
         Diagnostic := To_Unbounded_String
           ("a delta archive must be in the same directory as its parent: " & Parent_Path);
         return False;
      end if;

      Index.Parent_Name := To_Unbounded_String (Ada.Directories.Simple_Name (Parent_Path));
      Index.Parent_Size := Unsigned_64 (Ada.Directories.Size (Parent_Path));
      Index.Parent_SHA256 := To_Unbounded_String
        (Http_Client.Crypto.Digest_File_SHA256_Hex (Parent_Path));
      if Length (Index.Parent_SHA256) /= 64 then
         Diagnostic := To_Unbounded_String ("could not hash parent archive: " & Parent_Path);
         return False;
      end if;
      if not Load_Chain (Parent_Path, Password, Parent, Diagnostic) then
         return False;
      end if;
      Index.Depth := Positive (Parent.Layers.Length) + 1;
      for Position in Parent.Digests.Iterate loop
         State.Parent.Include (Text_Maps.Element (Position), Text_Maps.Key (Position));
      end loop;

      for Item of Entries loop
         Number := Number + 1;
         declare
            Path   : constant String := Backup.Paths.To_String (Item.Archive_Path);
            Is_Link : constant Boolean := Item.Kind = Backup.Scanner.Entry_Symlink;
            Known  : constant Boolean := Parent.View.Contains (Path);
            Crc    : Unsigned_32;
            Size   : Unsigned_64 := Item.Byte_Size;
            Row    : Backup.Incremental.Plan_Item :=
              (Archive_Path      => To_Unbounded_String (Path),
               Kind              =>
                 (if Is_Link then Backup.Incremental.Plan_Symlink
                  else Backup.Incremental.Plan_File),
               Method            =>
                 (if Is_Link then 0
                  else Backup.Zip.Method_Number (Item.Compression_Method)),
               Uncompressed_Size => Item.Byte_Size,
               Link_Target       => Item.Link_Target,
               Current_Index     => Number,
               others            => <>);
         begin
            if Index.Stored.Contains (Path) or else Index.Inherited.Contains (Path)
              or else Index.Copies.Contains (Path)
            then
               Diagnostic := To_Unbounded_String ("duplicate current archive path: " & Path);
               return False;
            end if;

            if not Read_Source (Item, Crc, Size, Diagnostic) then
               return False;
            end if;
            Row.Crc32 := Crc;

            if Known and then Unchanged (Item, Crc, Parent.View.Element (Path)) then
               Row.Decision := Backup.Incremental.Decision_Reused;
               Row.Method := Parent.View.Element (Path).Method;
               Row.Compressed_Size := Parent.View.Element (Path).Compressed_Size;
               Index.Inherited.Insert (Path);
            else
               Row.Decision :=
                 (if Known then Backup.Incremental.Decision_Modified
                  else Backup.Incremental.Decision_Added);
               if not Deduplicate then
                  Index.Stored.Insert (Path);
                  State.Kept.Append (Item);
                  Copied := False;
               elsif not Place (State, Parent.View, Index, Item, Crc, Size, Copied) then
                  Diagnostic := To_Unbounded_String ("could not hash source file: " & Path);
                  return False;
               end if;
               if Copied then
                  Row.Compressed_Size := 0;
               elsif Is_Link then
                  Row.Compressed_Size := Item.Byte_Size;
               elsif not Backup.Metadata.Estimate_Compressed_Size_For_Direct_Metadata
                 (Item.Compression_Method, Item.Source_Path, Size, Row.Compressed_Size)
               then
                  Diagnostic := To_Unbounded_String
                    ("could not measure the compressed size of " & Path);
                  return False;
               end if;
            end if;
            Backup.Incremental.Append_Item (Plan, Row);
         end;
      end loop;

      for Position in Parent.View.Iterate loop
         declare
            Path  : constant String := Entry_Maps.Key (Position);
            Prior : constant Backup.Verify.Verified_Entry := Entry_Maps.Element (Position);
         begin
            if not Index.Stored.Contains (Path) and then not Index.Inherited.Contains (Path)
              and then not Index.Copies.Contains (Path)
            then
               Backup.Incremental.Append_Item
                 (Plan,
                  (Archive_Path      => Prior.Archive_Path,
                   Decision          => Backup.Incremental.Decision_Removed,
                   Kind              =>
                     (case Prior.Kind is
                         when Backup.Verify.Entry_File      => Backup.Incremental.Plan_File,
                         when Backup.Verify.Entry_Directory => Backup.Incremental.Plan_Directory,
                         when Backup.Verify.Entry_Symlink   => Backup.Incremental.Plan_Symlink,
                         when Backup.Verify.Entry_Manifest  => Backup.Incremental.Plan_Manifest),
                   Method            => Prior.Method,
                   Crc32             => Prior.Crc32,
                   Compressed_Size   => Prior.Compressed_Size,
                   Uncompressed_Size => Prior.Uncompressed_Size,
                   Link_Target       => Prior.Link_Target,
                   others            => <>));
            end if;
         end;
      end loop;

      Entries := State.Kept;

      return True;
   end Select_Changes;
end Backup.Deltas;
