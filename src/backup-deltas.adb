with Ada.Containers;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Streams;
with Ada.Streams.Stream_IO;

with GNAT.OS_Lib;

with Http_Client.Crypto;

with Backup.Metadata;
with Backup.Paths;
with Backup.Private_Files;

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
   --  Adds blocks and the files assembled from them.
   Format_Line_3 : constant String := "backup-delta-v3";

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

   --  A range of an entry in some archive of a chain, and where it starts in the
   --  file that it is part of.
   type Extent is record
      Layer     : Positive;
      Stored_As : Unbounded_String;
      Start     : Unsigned_64 := 0;
      Offset    : Unsigned_64 := 0;
      Length    : Unsigned_64 := 0;
   end record;

   package Extent_Vectors is new Ada.Containers.Indefinite_Vectors
     (Index_Type   => Positive,
      Element_Type => Extent);

   function Before (Left, Right : Fragment) return Boolean is (Left.Offset < Right.Offset);

   package Fragment_Sorting is new Fragment_Vectors.Generic_Sorting (Before);

   --  Where the content of each file is.
   package Place_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Extent_Vectors.Vector,
      "="          => Extent_Vectors."=");

   --  The entry for a file whose content other entries hold: its own name and
   --  metadata, and the content and position in Content.
   function As_Copy
     (Path      : String;
      Metadata  : Backup.Zip.File_Metadata;
      Hard_Link : Unbounded_String;
      Content   : Backup.Verify.Verified_Entry) return Backup.Verify.Verified_Entry is
     ((Content with delta
         Archive_Path   => To_Unbounded_String (Path),
         Dos_Time       => Metadata.Dos_Time,
         Dos_Date       => Metadata.Dos_Date,
         External_Attrs => Metadata.External_Attrs,
         Has_Owner      => Metadata.Has_Owner,
         Owner_UID      => Metadata.Owner_UID,
         Owner_GID      => Metadata.Owner_GID,
         Xattr_Blob     => Metadata.Xattr_Blob,
         Hard_Link      => Hard_Link,
         Modified       => Metadata.Modified));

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

      procedure Metadata_Lines (Meta : Backup.Zip.File_Metadata; Hard_Link : Unbounded_String) is
      begin
         Line ("metadata " & Decimal (Unsigned_64 (Meta.Dos_Time)) & ' ' & Decimal (Unsigned_64 (Meta.Dos_Date))
               & ' ' & Decimal (Unsigned_64 (Meta.External_Attrs)) & (if Meta.Has_Owner then " 1 " else " 0 ")
               & Decimal (Unsigned_64 (Meta.Owner_UID)) & ' ' & Decimal (Unsigned_64 (Meta.Owner_GID))
               & ' ' & Decimal (Meta.Modified));
         Line ("xattrs=" & Escape (To_String (Meta.Xattr_Blob)));
         Line ("link=" & Escape (To_String (Hard_Link)));
      end Metadata_Lines;

      Format : constant String :=
        (if not Index.Assembled.Is_Empty or else not Index.Chunked.Is_Empty then Format_Line_3
         elsif Index.Parent_Name = "" or else not Index.Copies.Is_Empty or else not Index.Digests.Is_Empty
         then Format_Line_2
         else Format_Line);
   begin
      Line (Format);
      if Index.Parent_Name = "" then
         Line ("no-parent");
      else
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
      for Path of Index.Parts loop
         Line ("part " & Escape (Path));
      end loop;
      for Position in Index.Digests.Iterate loop
         Line ("digest " & Text_Maps.Element (Position) & ' ' & Escape (Text_Maps.Key (Position)));
      end loop;
      for Position in Index.Assembled.Iterate loop
         declare
            Item : Assembled_File renames Index.Assembled.Constant_Reference (Position);
         begin
            Line ("assembled " & Escape (Assembled_Maps.Key (Position)));
            Line ("content " & Decimal (Unsigned_64 (Item.Crc32)) & ' ' & Decimal (Item.Size)
                  & ' ' & Decimal (Unsigned_64 (Item.Pieces.Length)));
            Line ("sha256 " & Item.SHA256);
            Metadata_Lines (Item.Metadata, Item.Hard_Link);
            for Part of Item.Pieces loop
               Line ((if Part.From_Parent then "from-parent " else "from-stored ")
                     & Decimal (Part.Offset) & ' ' & Decimal (Part.Length) & ' '
                     & Escape (To_String (Part.Source)));
            end loop;
         end;
      end loop;
      for Position in Index.Chunked.Iterate loop
         declare
            Item : Chunk_List renames Index.Chunked.Constant_Reference (Position);
         begin
            Line ("chunks " & Escape (Chunk_Maps.Key (Position)));
            Line ("content " & Decimal (Unsigned_64 (Item.Content.Crc32)) & ' ' & Decimal (Item.Content.Size)
                  & ' ' & Decimal (Unsigned_64 (Item.Chunks.Length)));
            for Chunk of Item.Chunks loop
               Line (Chunk.SHA256 & ' ' & Decimal (Chunk.Length));
            end loop;
         end;
      end loop;
      for Position in Index.Copies.Iterate loop
         declare
            Item : Copied_File renames Index.Copies.Constant_Reference (Position);
         begin
            Line ("copy " & Escape (Copy_Maps.Key (Position)));
            Line ((if Item.From_Parent then "from-parent " else "from-stored ") & Escape (To_String (Item.Source)));
            Line ("content " & Decimal (Unsigned_64 (Item.Crc32)) & ' ' & Decimal (Item.Size));
            Metadata_Lines (Item.Metadata, Item.Hard_Link);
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
      Has_Parts : Boolean;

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
           or else Result.Copies.Contains (Path) or else Result.Assembled.Contains (Path)
           or else Result.Parts.Contains (Path)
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

      --  The lines that Metadata_Lines writes.
      procedure Read_Metadata
        (Metadata  : out Backup.Zip.File_Metadata;
         Hard_Link : out Unbounded_String)
      is
         Meta : constant Number_Array := Numbers (Value (Next_Line, "metadata"), 7);
      begin
         Metadata :=
           (Dos_Time       => Unsigned_16 (Bounded (Meta (1), Unsigned_64 (Unsigned_16'Last))),
            Dos_Date       => Unsigned_16 (Bounded (Meta (2), Unsigned_64 (Unsigned_16'Last))),
            External_Attrs => Unsigned_32 (Bounded (Meta (3), Unsigned_64 (Unsigned_32'Last))),
            Has_Owner      => Bounded (Meta (4), 1) = 1,
            Owner_UID      => Unsigned_32 (Bounded (Meta (5), Unsigned_64 (Unsigned_32'Last))),
            Owner_GID      => Unsigned_32 (Bounded (Meta (6), Unsigned_64 (Unsigned_32'Last))),
            Xattr_Blob     => To_Unbounded_String (Unescape (Value (Next_Line, "xattrs", '='))),
            Modified       => Meta (7));
         Hard_Link := To_Unbounded_String (Unescape (Value (Next_Line, "link", '=')));
      end Read_Metadata;

      procedure Add_Copy (Path : String) is
         Item   : Copied_File;
         Source : constant String := Next_Line;
      begin
         Item.From_Parent := Has_Key (Source, "from-parent");
         Item.Source := To_Unbounded_String
           (Checked_Path (Unescape (Value (Source, (if Item.From_Parent then "from-parent" else "from-stored")))));
         if (Item.From_Parent and then Result.Parent_Name = "")
           or else
             (not Item.From_Parent and then not Result.Stored.Contains (To_String (Item.Source))
              and then not Result.Assembled.Contains (To_String (Item.Source)))
         then
            raise Malformed with "copy without a source";
         end if;
         declare
            Content : constant Number_Array := Numbers (Value (Next_Line, "content"), 2);
         begin
            Item.Crc32 := Unsigned_32 (Bounded (Content (1), Unsigned_64 (Unsigned_32'Last)));
            Item.Size := Content (2);
         end;
         Read_Metadata (Item.Metadata, Item.Hard_Link);
         Result.Copies.Insert (Path, Item);
      end Add_Copy;

      procedure Add_Part (Path : String) is
      begin
         if Path'Length <= Parts_Folder'Length
           or else Path (Path'First .. Path'First + Parts_Folder'Length - 1) /= Parts_Folder
         then
            raise Malformed with "bad part name";
         end if;
         Result.Parts.Insert (Path);
      end Add_Part;

      --  A line "KEY OFFSET LENGTH PATH".
      function Next_Piece return Piece is
         Line        : constant String := Next_Line;
         From_Parent : constant Boolean := Has_Key (Line, "from-parent");
         Text        : constant String := Value (Line, (if From_Parent then "from-parent" else "from-stored"));
         Blanks      : Natural := 0;
      begin
         for I in Text'Range loop
            if Text (I) = ' ' then
               Blanks := Blanks + 1;
            end if;
            if Blanks = 2 then
               declare
                  Place : constant Number_Array := Numbers (Text (Text'First .. I - 1), 2);
                  Path  : constant String := Checked_Path (Unescape (Text (I + 1 .. Text'Last)));
               begin
                  if Place (2) = 0 or else (From_Parent and then Result.Parent_Name = "")
                    or else
                      (not From_Parent and then not Result.Stored.Contains (Path)
                       and then not Result.Parts.Contains (Path))
                  then
                     raise Malformed with "piece without a source";
                  end if;
                  return (To_Unbounded_String (Path), From_Parent, Place (1), Place (2));
               end;
            end if;
         end loop;
         raise Malformed with "bad piece";
      end Next_Piece;

      procedure Add_Assembled (Path : String) is
         Item    : Assembled_File;
         Content : constant Number_Array := Numbers (Value (Next_Line, "content"), 3);
         SHA256  : constant String := Value (Next_Line, "sha256");
      begin
         if not Is_Digest (SHA256) then
            raise Malformed with "bad digest";
         end if;
         Item.Crc32 := Unsigned_32 (Bounded (Content (1), Unsigned_64 (Unsigned_32'Last)));
         Item.Size := Content (2);
         Item.SHA256 := SHA256;
         Read_Metadata (Item.Metadata, Item.Hard_Link);
         for Number in 1 .. Content (3) loop
            Item.Pieces.Append (Next_Piece);
         end loop;
         Result.Assembled.Insert (Path, Item);
      end Add_Assembled;

      procedure Add_Chunks (Path : String) is
         Item    : Chunk_List;
         Content : constant Number_Array := Numbers (Value (Next_Line, "content"), 3);
         Total   : Unsigned_64 := 0;
      begin
         if Result.Chunked.Contains (Path)
           or else (not Result.Stored.Contains (Path) and then not Result.Assembled.Contains (Path))
         then
            raise Malformed with "blocks without a file";
         end if;
         Item.Content := (Unsigned_32 (Bounded (Content (1), Unsigned_64 (Unsigned_32'Last))), Content (2));
         for Number in 1 .. Content (3) loop
            declare
               Line  : constant String := Next_Line;
               Chunk : Backup.Chunks.Chunk;
            begin
               if Line'Length < 66 or else Line (Line'First + 64) /= ' '
                 or else not Is_Digest (Line (Line'First .. Line'First + 63))
               then
                  raise Malformed with "bad block";
               end if;
               Chunk.SHA256 := Line (Line'First .. Line'First + 63);
               Chunk.Length := Bounded
                 (Parse_Decimal (Line (Line'First + 65 .. Line'Last)), Backup.Chunks.Largest_Chunk);
               Total := Total + Chunk.Length;
               Item.Chunks.Append (Chunk);
            end;
         end loop;
         if Total /= Item.Content.Size then
            raise Malformed with "blocks do not add up";
         end if;
         Result.Chunked.Insert (Path, Item);
      end Add_Chunks;
   begin
      Result.Present := True;
      declare
         Format : constant String := Next_Line;
      begin
         Has_Parts := Format = Format_Line_3;
         Extended := Has_Parts or else Format = Format_Line_2;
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
            elsif Has_Parts and then Has_Key (Line, "part") then
               Add_Part (New_Path (Unescape (Value (Line, "part"))));
            elsif Has_Parts and then Has_Key (Line, "assembled") then
               Add_Assembled (New_Path (Unescape (Value (Line, "assembled"))));
            elsif Has_Parts and then Has_Key (Line, "chunks") then
               Add_Chunks (Unescape (Value (Line, "chunks")));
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
             (Result.Entries.Length /= Result.Index.Stored.Length + Result.Index.Parts.Length
              or else (for some Path of Result.Index.Stored => not Result.Entries.Contains (Path))
              or else (for some Path of Result.Index.Parts => not Result.Entries.Contains (Path)))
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

   --  Append the given range of a file that consists of From to Into.
   procedure Append_Slice
     (Into   : in out Extent_Vectors.Vector;
      From   : Extent_Vectors.Vector;
      Offset : Unsigned_64;
      Length : Unsigned_64)
   is
      Low       : Positive := From.First_Index;
      High      : Natural := From.Last_Index;
      Middle    : Positive;
      Position  : Unsigned_64 := Offset;
      Remaining : Unsigned_64 := Length;
   begin
      --  Find the last extent that starts at or before Offset.
      while Low < High loop
         Middle := (Low + High + 1) / 2;
         if From (Middle).Start <= Offset then
            Low := Middle;
         else
            High := Middle - 1;
         end if;
      end loop;
      while Remaining > 0 loop
         if Low > From.Last_Index or else Position - From (Low).Start >= From (Low).Length then
            raise Malformed with "a block lies outside its file";
         end if;
         declare
            Skip : constant Unsigned_64 := Position - From (Low).Start;
            Part : Extent := From.Element (Low);
         begin
            Part.Offset := Part.Offset + Skip;
            Part.Length := Unsigned_64'Min (Part.Length - Skip, Remaining);
            Part.Start := (if Into.Is_Empty then 0 else Into.Last_Element.Start + Into.Last_Element.Length);
            Into.Append (Part);
            Position := Position + Part.Length;
            Remaining := Remaining - Part.Length;
            Low := Low + 1;
         end;
      end loop;
   end Append_Slice;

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
      --  The files that are not a whole entry of some archive.
      Assembled    : Path_Sets.Set;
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
            Item          : Raw_Layers.Raw_Layer renames Raw.Constant_Reference (Number).Element.all;
            New_View      : Entry_Maps.Map;
            New_Places    : Place_Maps.Map;
            New_Digests   : Text_Maps.Map := Item.Index.Digests;
            New_Chunked   : Chunk_Maps.Map;
            New_Assembled : Path_Sets.Set;

            function Stored_Place (Path : String) return Extent_Vectors.Vector is
            begin
               return Result : Extent_Vectors.Vector do
                  Result.Append
                    (Extent'(Layer     => Number,
                             Stored_As => To_Unbounded_String (Path),
                             Length    => Item.Entries.Element (Path).Uncompressed_Size,
                             others    => 0));
               end return;
            end Stored_Place;

            --  Take over what is known about a file of the parent.
            procedure Inherit (Path, Source : String) is
            begin
               New_Places.Insert (Path, Places.Element (Source));
               if Result.Digests.Contains (Source) then
                  New_Digests.Insert (Path, Result.Digests.Element (Source));
               end if;
               if Result.Chunked.Contains (Source) then
                  New_Chunked.Insert (Path, Result.Chunked.Element (Source));
               end if;
               if Assembled.Contains (Source) then
                  New_Assembled.Insert (Path);
               end if;
            end Inherit;

            --  The same for a file of this archive.
            procedure Copy_Own (Path, Source : String) is
            begin
               New_Places.Insert (Path, New_Places.Element (Source));
               if New_Digests.Contains (Source) then
                  New_Digests.Insert (Path, New_Digests.Element (Source));
               end if;
               if New_Chunked.Contains (Source) then
                  New_Chunked.Insert (Path, New_Chunked.Element (Source));
               end if;
               if New_Assembled.Contains (Source) then
                  New_Assembled.Insert (Path);
               end if;
            end Copy_Own;

            --  The entry with the content of Source, which must be a file.
            function Content_Of
              (Source : String; From_Parent : Boolean) return Backup.Verify.Verified_Entry
            is
               Position : constant Entry_Maps.Cursor :=
                 (if From_Parent then Result.View.Find (Source)
                  elsif Item.Entries.Contains (Source) then Item.Entries.Find (Source)
                  else New_View.Find (Source));
            begin
               if not Entry_Maps.Has_Element (Position)
                 or else Entry_Maps.Element (Position).Kind /= Backup.Verify.Entry_File
               then
                  raise Malformed with "no content in " & Source;
               end if;
               return Entry_Maps.Element (Position);
            end Content_Of;

            procedure Add_Assembled (Path : String; File : Assembled_File) is
               Extents : Extent_Vectors.Vector;
               Total   : Unsigned_64 := 0;
            begin
               for Part of File.Pieces loop
                  declare
                     Source  : constant String := To_String (Part.Source);
                     Content : constant Backup.Verify.Verified_Entry := Content_Of (Source, Part.From_Parent);
                  begin
                     if Part.Length > File.Size - Total or else Part.Offset > Content.Uncompressed_Size
                       or else Part.Length > Content.Uncompressed_Size - Part.Offset
                     then
                        raise Malformed with "a block lies outside its file";
                     end if;
                     Total := Total + Part.Length;
                     Append_Slice
                       (Extents, (if Part.From_Parent then Places.Element (Source) else Stored_Place (Source)),
                        Part.Offset, Part.Length);
                  end;
               end loop;
               if Total /= File.Size or else File.Size = 0 then
                  raise Malformed with "the blocks do not add up to " & Path;
               end if;
               New_View.Insert
                 (Path,
                  As_Copy
                    (Path, File.Metadata, File.Hard_Link,
                     (Crc32 => File.Crc32, Uncompressed_Size => File.Size, others => <>)));
               New_Places.Insert (Path, Extents);
               New_Digests.Insert (Path, File.SHA256);
               New_Assembled.Insert (Path);
            end Add_Assembled;
         begin
            for Position in Item.Entries.Iterate loop
               if not Item.Index.Parts.Contains (Entry_Maps.Key (Position)) then
                  New_View.Insert (Entry_Maps.Key (Position), Entry_Maps.Element (Position));
                  New_Places.Insert (Entry_Maps.Key (Position), Stored_Place (Entry_Maps.Key (Position)));
               end if;
            end loop;
            for Path of Item.Index.Inherited loop
               if not Result.View.Contains (Path) then
                  Diagnostic := Item.Path
                    & " expects an entry that its parent does not have: " & Path;
                  return False;
               end if;
               New_View.Insert (Path, Result.View.Element (Path));
               Inherit (Path, Path);
            end loop;
            for Position in Item.Index.Assembled.Iterate loop
               Add_Assembled (Assembled_Maps.Key (Position), Assembled_Maps.Element (Position));
            end loop;
            --  Ignore the blocks of a file that changed before it was stored.
            for Position in Item.Index.Chunked.Iterate loop
               declare
                  Path  : constant String := Chunk_Maps.Key (Position);
                  Known : Backup.Zip.Content_Identity renames
                    Item.Index.Chunked.Constant_Reference (Position).Content;
               begin
                  if New_View.Element (Path).Crc32 = Known.Crc32
                    and then New_View.Element (Path).Uncompressed_Size = Known.Size
                  then
                     New_Chunked.Insert (Path, Chunk_Maps.Element (Position));
                  end if;
               end;
            end loop;
            for Position in Item.Index.Copies.Iterate loop
               declare
                  Path    : constant String := Copy_Maps.Key (Position);
                  Copy    : constant Copied_File := Copy_Maps.Element (Position);
                  Source  : constant String := To_String (Copy.Source);
                  Content : constant Backup.Verify.Verified_Entry := Content_Of (Source, Copy.From_Parent);
               begin
                  if Content.Crc32 /= Copy.Crc32 or else Content.Uncompressed_Size /= Copy.Size then
                     Diagnostic := Item.Path & " has no content for the copied file " & Path;
                     return False;
                  end if;
                  New_View.Insert (Path, As_Copy (Path, Copy.Metadata, Copy.Hard_Link, Content));
                  if Copy.From_Parent then
                     Inherit (Path, Source);
                  else
                     Copy_Own (Path, Source);
                  end if;
               end;
            end loop;
            Result.View.Move (New_View);
            Result.Digests.Move (New_Digests);
            Result.Chunked.Move (New_Chunked);
            Places.Move (New_Places);
            Assembled.Move (New_Assembled);
         exception
            when Error : Malformed =>
               Diagnostic := Item.Path & ": " & Ada.Exceptions.Exception_Message (Error);
               return False;
         end;
      end loop;

      for Item of Raw loop
         Result.Layers.Append (Layer'(Archive_Path => Item.Path, others => <>));
      end loop;
      for Position in Places.Iterate loop
         declare
            Path    : constant String := Place_Maps.Key (Position);
            Extents : Extent_Vectors.Vector renames Places.Constant_Reference (Position);
            Is_New  : Boolean;
         begin
            if Assembled.Contains (Path) then
               Result.Layers.Reference (1).Assembled.Insert (Path, Result.View.Element (Path));
               for Part of Extents loop
                  declare
                     Sources : Source_Maps.Map renames Result.Layers.Reference (Part.Layer).Sources;
                     Name    : constant String := To_String (Part.Stored_As);
                     Where   : Source_Maps.Cursor;
                  begin
                     Sources.Insert
                       (Name, (Stored => Raw.Constant_Reference (Part.Layer).Entries.Element (Name), others => <>),
                        Where, Is_New);
                     Sources.Reference (Where).Fragments.Append
                       (Fragment'(To_Unbounded_String (Path), Part.Start, Part.Offset, Part.Length));
                  end;
               end loop;
            else
               declare
                  Place   : Extent renames Extents.Constant_Reference (1);
                  Targets : Target_Maps.Map renames Result.Layers.Reference (Place.Layer).Targets;
                  Where   : Target_Maps.Cursor;
               begin
                  Targets.Insert
                    (To_String (Place.Stored_As), Backup.Verify.Entry_Vectors.Empty_Vector, Where, Is_New);
                  Targets.Reference (Where).Append (Result.View.Element (Path));
               end;
            end if;
         end;
      end loop;
      for Item of Result.Layers loop
         for Source of Item.Sources loop
            Fragment_Sorting.Sort (Source.Fragments);
         end loop;
      end loop;
      return True;
   end Load_Chain;

   type Location is record
      Path   : Unbounded_String;
      Offset : Unsigned_64 := 0;
   end record;

   package Location_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Location);

   --  Places the scanned files for an archive with each content stored once.
   type Placement is record
      Kept          : Backup.Scanner.Entry_Vectors.Vector;
      --  Path that holds a content, by SHA-256.
      Here          : Text_Maps.Map;
      Parent        : Text_Maps.Map;
      --  The same for blocks. Here they are in entries of the archive, in the
      --  parent's backup in files.
      Here_Blocks   : Location_Maps.Map;
      Parent_Blocks : Location_Maps.Map;
   end record;

   procedure Add_Blocks
     (Blocks : in out Location_Maps.Map;
      Path   : String;
      Chunks : Backup.Chunks.Chunk_Vectors.Vector)
   is
      Offset : Unsigned_64 := 0;
      Where  : Location_Maps.Cursor;
      Is_New : Boolean;
   begin
      for Chunk of Chunks loop
         Blocks.Insert (Chunk.SHA256, (To_Unbounded_String (Path), Offset), Where, Is_New);
         Offset := Offset + Chunk.Length;
      end loop;
   end Add_Blocks;

   procedure Prepare (Parts : in out Part_Files; Output_Path : String) is
   begin
      Parts.Output := To_Unbounded_String (Output_Path);
   end Prepare;

   overriding procedure Finalize (Parts : in out Part_Files) is
      Folder : constant String := To_String (Parts.Folder);
   begin
      Parts.Folder := Null_Unbounded_String;
      if Folder /= "" and then Ada.Directories.Exists (Folder) then
         Ada.Directories.Delete_Tree (Folder);
      end if;
   exception
      when others =>
         null;
   end Finalize;

   --  The path for the temporary file of a part, or "" without a folder for it.
   function New_Part_File (Parts : in out Part_Files; Number : Positive) return String is
      Output : constant String := To_String (Parts.Output);
      Direct : constant Boolean :=
        Ada.Directories.Exists (Output)
        and then Ada.Directories.Kind (Output) /= Ada.Directories.Ordinary_File;
   begin
      if Parts.Folder = "" then
         --  The name makes a job clean the folder up after a crash.
         Parts.Folder := To_Unbounded_String
           (Backup.Private_Files.Work_Folder (if Direct then Output else Output & ".phase19-writing.zip.0"));
      end if;
      return
        (if Parts.Folder = "" then ""
         else Ada.Directories.Compose (To_String (Parts.Folder), "part" & Decimal (Unsigned_64 (Number))));
   end New_Part_File;

   type Place_Outcome is
     (Place_Stored,
      Place_Copied,
      Place_Assembled,
      Place_Failed);

   --  Store only the new blocks of Item if other files have enough of the rest.
   --  Place_Stored leaves everything as it was. New_Size is the size of the new
   --  blocks, and Part the entry for them, if any was added to State.Kept.
   function Assemble
     (State      : in out Placement;
      Index      : in out Delta_Index;
      Parts      : in out Part_Files;
      Item       : Backup.Scanner.Discovered_Entry;
      Content    : Backup.Chunks.File_Content;
      New_Size   : out Unsigned_64;
      Diagnostic : out Unbounded_String) return Place_Outcome
   is
      Path      : constant String := Backup.Paths.To_String (Item.Archive_Path);
      Number    : constant Positive := Natural (Index.Assembled.Length) + 1;
      Part_Name : constant String := Parts_Folder & Decimal (Unsigned_64 (Number));
      File      : Assembled_File;
      Own       : Location_Maps.Map;
      Wanted    : Backup.Chunks.Placed_Chunk_Vectors.Vector;
      Offset    : Unsigned_64 := 0;
      Reused    : Unsigned_64 := 0;

      procedure Add_Piece (Found : Location; From_Parent : Boolean; Length : Unsigned_64) is
      begin
         if not File.Pieces.Is_Empty then
            declare
               Last : Piece renames File.Pieces.Reference (File.Pieces.Last_Index);
            begin
               if Last.From_Parent = From_Parent and then Last.Source = Found.Path
                 and then Last.Offset + Last.Length = Found.Offset
               then
                  Last.Length := Last.Length + Length;
                  return;
               end if;
            end;
         end if;
         File.Pieces.Append (Piece'(Found.Path, From_Parent, Found.Offset, Length));
      end Add_Piece;
   begin
      New_Size := 0;
      Diagnostic := Null_Unbounded_String;
      for Chunk of Content.Chunks loop
         if State.Here_Blocks.Contains (Chunk.SHA256) then
            Add_Piece (State.Here_Blocks.Element (Chunk.SHA256), False, Chunk.Length);
            Reused := Reused + Chunk.Length;
         elsif State.Parent_Blocks.Contains (Chunk.SHA256) then
            Add_Piece (State.Parent_Blocks.Element (Chunk.SHA256), True, Chunk.Length);
            Reused := Reused + Chunk.Length;
         else
            if not Own.Contains (Chunk.SHA256) then
               Own.Insert (Chunk.SHA256, (To_Unbounded_String (Part_Name), New_Size));
               Wanted.Append (Backup.Chunks.Placed_Chunk'(Offset, Chunk));
               New_Size := New_Size + Chunk.Length;
            end if;
            Add_Piece (Own.Element (Chunk.SHA256), False, Chunk.Length);
         end if;
         Offset := Offset + Chunk.Length;
      end loop;
      --  Other ZIP tools cannot read an assembled file, so it has to be worth it.
      if Reused < Content.Size / 10 then
         return Place_Stored;
      end if;

      if not Wanted.Is_Empty then
         if Parts.Output /= "" then
            declare
               Part   : Backup.Scanner.Discovered_Entry := Item;
               Target : constant String := New_Part_File (Parts, Number);
               Source : constant String := Backup.Paths.To_String (Item.Source_Path);
               Status : constant Backup.Chunks.Copy_Status :=
                 (if Target = "" then Backup.Chunks.Copy_Failed
                  else Backup.Chunks.Copy_Chunks (Source, Target, Wanted));
            begin
               case Status is
                  when Backup.Chunks.Copied =>
                     null;
                  when Backup.Chunks.Source_Changed =>
                     --  Store whatever the file holds when the archive is written.
                     return Place_Stored;
                  when Backup.Chunks.Copy_Failed =>
                     Diagnostic := To_Unbounded_String ("could not write a temporary file for " & Path);
                     return Place_Failed;
               end case;
               GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp (Target, GNAT.OS_Lib.File_Time_Stamp (Source));
               Part.Source_Path := Backup.Paths.Normalize_File_System_Path (Target);
               Part.Byte_Size := New_Size;
               Part.Hard_Link := Null_Unbounded_String;
               if Backup.Paths.Make_Archive_Path (Part_Name, Part.Archive_Path) /= Backup.Paths.Valid then
                  raise Program_Error with "invalid part name";
               end if;
               State.Kept.Append (Part);
            end;
         end if;
         Index.Parts.Insert (Part_Name);
         for Position in Own.Iterate loop
            State.Here_Blocks.Insert (Location_Maps.Key (Position), Location_Maps.Element (Position));
         end loop;
      end if;

      File.Crc32 := Content.Crc32;
      File.Size := Content.Size;
      File.SHA256 := Content.SHA256;
      File.Metadata := Backup.Zip.Read_File_Metadata (Item.Source_Path);
      File.Hard_Link := Item.Hard_Link;
      Index.Assembled.Insert (Path, File);
      Index.Chunked.Insert (Path, ((Content.Crc32, Content.Size), Content.Chunks));
      return Place_Assembled;
   end Assemble;

   --  Record Item in Index as a copy if its content is stored already, or as an
   --  assembled file if many of its blocks are. Otherwise keep it for the archive.
   --  View is the backup of the parent. Its content must match as well: the file
   --  may have changed between being read and being stored when that was made.
   function Place
     (State      : in out Placement;
      View       : Entry_Maps.Map;
      Index      : in out Delta_Index;
      Parts      : in out Part_Files;
      Item       : Backup.Scanner.Discovered_Entry;
      New_Size   : out Unsigned_64;
      Diagnostic : out Unbounded_String) return Place_Outcome
   is
      Path    : constant String := Backup.Paths.To_String (Item.Archive_Path);
      Content : Backup.Chunks.File_Content;

      function Keep return Place_Outcome is
      begin
         Index.Stored.Insert (Path);
         State.Kept.Append (Item);
         return Place_Stored;
      end Keep;

      function Copy_Of (Source : String; From_Parent : Boolean) return Place_Outcome is
      begin
         New_Size := 0;
         Index.Copies.Insert
           (Path,
            (Source      => To_Unbounded_String (Source),
             From_Parent => From_Parent,
             Crc32       => Content.Crc32,
             Size        => Content.Size,
             Metadata    => Backup.Zip.Read_File_Metadata (Item.Source_Path),
             Hard_Link   => Item.Hard_Link));
         return Place_Copied;
      end Copy_Of;
   begin
      Diagnostic := Null_Unbounded_String;
      New_Size := Item.Byte_Size;
      if Item.Kind /= Backup.Scanner.Entry_File then
         return Keep;
      elsif not Backup.Chunks.Read_File (Backup.Paths.To_String (Item.Source_Path), Content) then
         Diagnostic := To_Unbounded_String ("could not read source file: " & Path);
         return Place_Failed;
      elsif Content.Size /= Item.Byte_Size then
         Diagnostic := To_Unbounded_String ("source file changed while it was being read: " & Path);
         return Place_Failed;
      elsif Content.Size = 0 then
         return Keep;
      elsif State.Here.Contains (Content.SHA256) then
         return Copy_Of (State.Here.Element (Content.SHA256), From_Parent => False);
      elsif State.Parent.Contains (Content.SHA256) then
         declare
            Source : constant String := State.Parent.Element (Content.SHA256);
         begin
            if View.Element (Source).Crc32 = Content.Crc32
              and then View.Element (Source).Uncompressed_Size = Content.Size
            then
               return Copy_Of (Source, From_Parent => True);
            end if;
         end;
      end if;

      if Content.Size >= Backup.Chunks.Smallest_File then
         declare
            Outcome : constant Place_Outcome :=
              Assemble (State, Index, Parts, Item, Content, New_Size, Diagnostic);
         begin
            if Outcome = Place_Assembled then
               State.Here.Insert (Content.SHA256, Path);
            end if;
            if Outcome /= Place_Stored then
               return Outcome;
            end if;
         end;
         New_Size := Item.Byte_Size;
         Index.Chunked.Insert (Path, ((Content.Crc32, Content.Size), Content.Chunks));
         Add_Blocks (State.Here_Blocks, Path, Content.Chunks);
      end if;
      State.Here.Insert (Content.SHA256, Path);
      Index.Digests.Insert (Path, Content.SHA256);
      return Keep;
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
      Parts      : in out Part_Files;
      Diagnostic : out Unbounded_String)
      return Boolean
   is
      State    : Placement;
      New_Size : Unsigned_64;
   begin
      Index := (Present => True, others => <>);
      Diagnostic := Null_Unbounded_String;
      for Item of Entries loop
         if Place (State, Entry_Maps.Empty_Map, Index, Parts, Item, New_Size, Diagnostic) = Place_Failed then
            return False;
         end if;
      end loop;
      Entries := State.Kept;
      return True;
   end Select_Distinct;

   function Expected_Content (Index : Delta_Index) return Backup.Zip.Content_Maps.Map is
      Result : Backup.Zip.Content_Maps.Map;

      procedure Expect (Path : String; Content : Backup.Zip.Content_Identity) is
      begin
         if not Index.Stored.Contains (Path) then
            return;
         end if;
         --  All users of one file saw the same digest. If their CRCs differ,
         --  a file changed in between, and no content can satisfy both.
         if Result.Contains (Path) and then Backup.Zip."/=" (Result.Element (Path), Content) then
            Result.Replace (Path, (0, Unsigned_64'Last));
         else
            Result.Include (Path, Content);
         end if;
      end Expect;
   begin
      for Item of Index.Copies loop
         if not Item.From_Parent then
            Expect (To_String (Item.Source), (Item.Crc32, Item.Size));
         end if;
      end loop;
      for Item of Index.Assembled loop
         for Part of Item.Pieces loop
            if not Part.From_Parent and then Index.Chunked.Contains (To_String (Part.Source)) then
               Expect (To_String (Part.Source), Index.Chunked.Element (To_String (Part.Source)).Content);
            end if;
         end loop;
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
      if not Index.Parts.Is_Empty then
         declare
            Files : Backup.Verify.Entry_Vectors.Vector;
         begin
            for Item of Entries loop
               if not Index.Parts.Contains (To_String (Item.Archive_Path)) then
                  Files.Append (Item);
               end if;
            end loop;
            Entries := Files;
         end;
      end if;
      for Position in Index.Copies.Iterate loop
         declare
            Copy : constant Copied_File := Copy_Maps.Element (Position);
         begin
            Entries.Append
              (As_Copy
                 (Copy_Maps.Key (Position), Copy.Metadata, Copy.Hard_Link,
                  (Crc32 => Copy.Crc32, Uncompressed_Size => Copy.Size, others => <>)));
         end;
      end loop;
      for Position in Index.Assembled.Iterate loop
         declare
            File : Assembled_File renames Index.Assembled.Constant_Reference (Position);
         begin
            Entries.Append
              (As_Copy
                 (Assembled_Maps.Key (Position), File.Metadata, File.Hard_Link,
                  (Crc32 => File.Crc32, Uncompressed_Size => File.Size, others => <>)));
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
      Parts       : in out Part_Files;
      Diagnostic  : out Unbounded_String)
      return Boolean
   is
      Parent : Chain;
      State  : Placement;
      Outcome  : Place_Outcome;
      New_Size : Unsigned_64;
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
      for Position in Parent.Chunked.Iterate loop
         Add_Blocks (State.Parent_Blocks, Chunk_Maps.Key (Position), Chunk_Maps.Element (Position).Chunks);
      end loop;

      for Item of Entries loop
         Number := Number + 1;
         declare
            Path   : constant String := Backup.Paths.To_String (Item.Archive_Path);
            Is_Link : constant Boolean := Item.Kind = Backup.Scanner.Entry_Symlink;
            Known  : constant Boolean := Parent.View.Contains (Path);
            Crc    : Unsigned_32;
            Size   : Unsigned_64 := Item.Byte_Size;
            --  The entry that holds the content in this archive.
            Measured : Backup.Scanner.Discovered_Entry := Item;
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
              or else Index.Copies.Contains (Path) or else Index.Assembled.Contains (Path)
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
                  Outcome := Place_Stored;
               else
                  Outcome := Place (State, Parent.View, Index, Parts, Item, New_Size, Diagnostic);
               end if;
               if Outcome = Place_Assembled and then New_Size > 0 and then Parts.Output /= "" then
                  Measured := State.Kept.Last_Element;
               end if;
               if Outcome = Place_Failed then
                  return False;
               elsif Outcome = Place_Copied
                 or else (Outcome = Place_Assembled and then (New_Size = 0 or else Parts.Output = ""))
               then
                  --  A dry run does not compress the new blocks.
                  Row.Compressed_Size := New_Size;
               elsif Is_Link then
                  Row.Compressed_Size := Item.Byte_Size;
               elsif not Backup.Metadata.Estimate_Compressed_Size_For_Direct_Metadata
                 (Item.Compression_Method,
                  Measured.Source_Path, Measured.Byte_Size, Row.Compressed_Size)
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
              and then not Index.Copies.Contains (Path) and then not Index.Assembled.Contains (Path)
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
