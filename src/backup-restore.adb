with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Streams;
with Ada.Streams.Stream_IO;
with Interfaces;
with Zlib;

with Hostkit.Fs;
with Http_Client.Crypto;

with Backup.Deltas;
with Backup.Encryption;
with Backup.Platform;
with Backup.Private_Files;
with Backup.Restore_Syntax;
with Backup.Zip_Images;
with Backup.Zip_Payloads;
with GNAT.OS_Lib;

package body Backup.Restore is
   use Ada.Streams;
   use Ada.Streams.Stream_IO;

   use Ada.Strings.Unbounded;
   use Interfaces;
   use Backup.Zip_Images;
   use Backup.Zip_Payloads;
   use type Backup.CLI.Symlink_Mode;
   use type Backup.CLI.Restore_Conflict_Mode;
   use type Backup.Verify.Verify_Status;
   use type Backup.Verify.Entry_Kind;
   use type Backup.Encryption.Envelope_Status;
   use type Backup.Encryption.Password_Source_Kind;
   use type Ada.Directories.File_Kind;

   function Status_Text (Status : Restore_Status) return String is
   begin
      return Backup.Restore_Syntax.Status_Text (Status);
   end Status_Text;

   function Decimal (Value : Unsigned_64) return String is
      Image : constant String := Unsigned_64'Image (Value);
   begin
      return Image (Image'First + 1 .. Image'Last);
   end Decimal;

   procedure Append_Escape
     (Result : in out Unbounded_String;
      Code   : Character)
   is
   begin
      Append (Result, '\');
      Append (Result, Code);
   end Append_Escape;

   function Json_Escape (Text : String) return String is
      Result : Unbounded_String;
      Hex    : constant array (Natural range 0 .. 15) of Character :=
        "0123456789abcdef";
      Code   : Natural;
   begin
      for Ch of Text loop
         case Ch is
            when '"' => Append_Escape (Result, '"');
            when '\' => Append_Escape (Result, '\');
            when ASCII.BS => Append_Escape (Result, 'b');
            when ASCII.HT => Append_Escape (Result, 't');
            when ASCII.LF => Append_Escape (Result, 'n');
            when ASCII.FF => Append_Escape (Result, 'f');
            when ASCII.CR => Append_Escape (Result, 'r');
            when others =>
               Code := Character'Pos (Ch);
               if Code < 32 then
                  Append (Result, "\u00");
                  Append (Result, Hex (Code / 16));
                  Append (Result, Hex (Code mod 16));
               else
                  Append (Result, Ch);
               end if;
         end case;
      end loop;
      return To_String (Result);
   end Json_Escape;

   function Q (Text : String) return String is
   begin
      return '"' & Json_Escape (Text) & '"';
   end Q;

   function Local_Payload_First
     (Data : Image;
      Item : Backup.Verify.Verified_Entry;
      Pos  : out Stream_Element_Offset)
      return Boolean
   is
      Local : constant Stream_Element_Offset :=
        Stream_Element_Offset (Item.Local_Offset);
      Name_Len  : Unsigned_16;
      Extra_Len : Unsigned_16;
   begin
      if not Fits (Data, Item.Local_Offset, 30) then
         return False;
      end if;
      Name_Len := U16_At (Data, Local + 26);
      Extra_Len := U16_At (Data, Local + 28);
      Pos := Local + 30 + Stream_Element_Offset (Name_Len)
        + Stream_Element_Offset (Extra_Len);
      return Fits (Data, Unsigned_64 (Pos), Item.Compressed_Size);
   end Local_Payload_First;

   function Is_Symbolic_Link (Path : String) return Boolean is
   begin
      --  Hostkit.Fs.Is_Link, not GNAT.OS_Lib.Is_Symbolic_Link: the latter answers False
      --  for every path on Windows (it wants an lstat there is none of), which silently
      --  disabled the symlink-escape guards there. Hostkit asks the reparse-point bit.
      return Hostkit.Fs.Is_Link (Path);
   exception
      when others =>
         return False;
   end Is_Symbolic_Link;

   function Is_Path_Separator (Char : Character) return Boolean is
   begin
      return Char = '/' or else Char = '\';
   end Is_Path_Separator;

   function Existing_Component_Is_Symlink
     (Path       : String;
      Diagnostic : out Unbounded_String)
      return Boolean
   is
      Current   : Unbounded_String;
      Seg_Begin : Positive;
   begin
      Diagnostic := Null_Unbounded_String;

      if Path'Length = 0 then
         return False;
      end if;

      --  Establish the root, then walk each existing component and ask whether it is a
      --  link. A POSIX "/..." roots at "/"; a Windows drive ("C:\..." or "C:/...") roots
      --  at "C:", which Ada.Directories.Compose will not take as a name, so the drive is
      --  joined by hand. Both separators are honoured -- the caller mixes them on Windows.
      if Is_Path_Separator (Path (Path'First)) then
         Current   := To_Unbounded_String (Path (Path'First .. Path'First));
         Seg_Begin := Path'First + 1;
      elsif Path'Length >= 2
        and then Path (Path'First + 1) = ':'
        and then (Path (Path'First) in 'A' .. 'Z'
                  or else Path (Path'First) in 'a' .. 'z')
      then
         Current   := To_Unbounded_String (Path (Path'First .. Path'First + 1));
         Seg_Begin := Path'First + 2;
         if Seg_Begin <= Path'Last and then Is_Path_Separator (Path (Seg_Begin)) then
            Seg_Begin := Seg_Begin + 1;
         end if;
      else
         Current   := To_Unbounded_String (".");
         Seg_Begin := Path'First;
      end if;

      for Index in Seg_Begin .. Path'Last + 1 loop
         if Index = Path'Last + 1 or else Is_Path_Separator (Path (Index)) then
            if Index > Seg_Begin then
               declare
                  Segment : constant String := Path (Seg_Begin .. Index - 1);
                  Root    : constant String := To_String (Current);
               begin
                  if Root = "/" then
                     Current := To_Unbounded_String ("/" & Segment);
                  elsif Root'Length >= 2 and then Root (Root'Last) = ':' then
                     Current := To_Unbounded_String (Root & '\' & Segment);
                  else
                     Current := To_Unbounded_String
                       (Ada.Directories.Compose (Root, Segment));
                  end if;

                  if Ada.Directories.Exists (To_String (Current))
                    and then Is_Symbolic_Link (To_String (Current))
                  then
                     Diagnostic := To_Unbounded_String
                       ("target path component is a symbolic link: "
                        & To_String (Current));
                     return True;
                  end if;
               end;
            end if;
            Seg_Begin := Index + 1;
         end if;
      end loop;

      return False;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         --  Defensive: an undecomposable component should not crash extraction. With the
         --  drive-letter root handled above this should not fire, but keep the guard.
         Diagnostic := Null_Unbounded_String;
         return False;
   end Existing_Component_Is_Symlink;

   function Existing_Ancestor_Is_Symlink
     (Output_Dir   : String;
      Archive_Path : String;
      Diagnostic   : out Unbounded_String)
      return Boolean
   is
      Current       : Unbounded_String := To_Unbounded_String (Output_Dir);
      Segment_Start : Positive := Archive_Path'First;
   begin
      Diagnostic := Null_Unbounded_String;

      if Ada.Directories.Exists (Output_Dir)
        and then Is_Symbolic_Link (Output_Dir)
      then
         Diagnostic := To_Unbounded_String
           ("output directory is a symbolic link: " & Output_Dir);
         return True;
      end if;

      for Index in Archive_Path'Range loop
         if Archive_Path (Index) = '/' then
            Current := To_Unbounded_String
              (Ada.Directories.Compose
                 (To_String (Current), Archive_Path (Segment_Start .. Index - 1)));
            if Ada.Directories.Exists (To_String (Current))
              and then Is_Symbolic_Link (To_String (Current))
            then
               Diagnostic := To_Unbounded_String
                 ("destination parent is a symbolic link: " & To_String (Current));
               return True;
            end if;
            Segment_Start := Index + 1;
         end if;
      end loop;

      return False;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         --  As in Existing_Component_Is_Symlink: a Windows drive-letter root is not a
         --  valid simple name for Compose. Best-effort guard, so proceed rather than fail.
         Diagnostic := Null_Unbounded_String;
         return False;
   end Existing_Ancestor_Is_Symlink;

   function Destination_Path
     (Output_Dir   : String;
      Archive_Path : String)
      return String
   is
      Result        : Unbounded_String := To_Unbounded_String (Output_Dir);
      Segment_Start : Positive := Archive_Path'First;
   begin
      for Index in Archive_Path'Range loop
         if Archive_Path (Index) = '/' then
            Result := To_Unbounded_String
              (Ada.Directories.Compose
                 (To_String (Result), Archive_Path (Segment_Start .. Index - 1)));
            Segment_Start := Index + 1;
         end if;
      end loop;
      return Ada.Directories.Compose
        (To_String (Result), Archive_Path (Segment_Start .. Archive_Path'Last));
   end Destination_Path;

   function Parent_Directory (Path : String) return String is
   begin
      return Ada.Directories.Containing_Directory (Path);
   exception
      when others =>
         return ".";
   end Parent_Directory;

   procedure Remove_Partial_File (Path : String) is
   begin
      if Ada.Directories.Exists (Path)
        and then Ada.Directories.Kind (Path) = Ada.Directories.Ordinary_File
      then
         Ada.Directories.Delete_File (Path);
      end if;
   exception
      when others =>
         null;
   end Remove_Partial_File;

   procedure Delete_If_Exists (Path : String) is
   begin
      if Ada.Directories.Exists (Path) then
         Ada.Directories.Delete_File (Path);
      end if;
   exception
      when others =>
         null;
   end Delete_If_Exists;

   function Blob_U16 (Blob : String; Pos : Positive) return Unsigned_16 is
   begin
      return Unsigned_16 (Character'Pos (Blob (Pos)))
        or Shift_Left (Unsigned_16 (Character'Pos (Blob (Pos + 1))), 8);
   end Blob_U16;

   function Blob_U32 (Blob : String; Pos : Positive) return Unsigned_32 is
   begin
      return Unsigned_32 (Character'Pos (Blob (Pos)))
        or Shift_Left (Unsigned_32 (Character'Pos (Blob (Pos + 1))), 8)
        or Shift_Left (Unsigned_32 (Character'Pos (Blob (Pos + 2))), 16)
        or Shift_Left (Unsigned_32 (Character'Pos (Blob (Pos + 3))), 24);
   end Blob_U32;

   procedure Apply_Xattrs
     (Path : String;
      Blob : Unbounded_String)
   is
      Data : constant String := To_String (Blob);
      Pos  : Positive := Data'First + 2;
   begin
      if Data'Length < 2 then
         return;
      end if;

      for I in 1 .. Natural (Blob_U16 (Data, Data'First)) loop
         exit when Pos + 5 > Data'Last;
         declare
            Name_Length  : constant Natural := Natural (Blob_U16 (Data, Pos));
            Value_Length : constant Natural := Natural (Blob_U32 (Data, Pos + 2));
            Name_First   : constant Positive := Pos + 6;
            Name_Last    : constant Natural := Name_First + Name_Length - 1;
            Value_First  : constant Positive := Name_First + Name_Length;
            Value_Last   : constant Natural := Value_First + Value_Length - 1;
         begin
            exit when Name_Length = 0 or else Name_Last > Data'Last;
            exit when Value_Length > 0 and then Value_Last > Data'Last;
            declare
               Name : constant String := Data (Name_First .. Name_Last);
               Ignored : Natural;
               pragma Unreferenced (Ignored);
            begin
               if Value_Length = 0 then
                  Ignored := (if Backup.Platform.Set_Xattr (Path, Name, "") then 0 else 1);
               else
                  declare
                     Value : constant String := Data (Value_First .. Value_Last);
                  begin
                     Ignored := (if Backup.Platform.Set_Xattr (Path, Name, Value) then 0 else 1);
                  end;
               end if;
            exception
               when others =>
                  null;
            end;
            Pos := Value_First + Value_Length;
         end;
      end loop;
   exception
      when others =>
         null;
   end Apply_Xattrs;

   procedure Apply_File_Metadata
     (Path : String;
      Item : Backup.Verify.Verified_Entry)
   is
      Mode_Value : constant Unsigned_32 :=
        Shift_Right (Item.External_Attrs, 16) and 16#0FFF#;
      function Modified return GNAT.OS_Lib.OS_Time is
        (if Item.Modified > 0 then
            GNAT.OS_Lib.To_Ada (GNAT.OS_Lib.time_t (Item.Modified))
         else
            --  Despite its name this takes local time, as other ZIP tools write it.
            GNAT.OS_Lib.GM_Time_Of
              (Year   => GNAT.OS_Lib.Year_Type (1980 + Shift_Right (Item.Dos_Date, 9)),
               Month  => GNAT.OS_Lib.Month_Type (Shift_Right (Item.Dos_Date, 5) and 16#000F#),
               Day    => GNAT.OS_Lib.Day_Type (Item.Dos_Date and 16#001F#),
               Hour   => GNAT.OS_Lib.Hour_Type (Shift_Right (Item.Dos_Time, 11)),
               Minute => GNAT.OS_Lib.Minute_Type (Shift_Right (Item.Dos_Time, 5) and 16#003F#),
               Second => GNAT.OS_Lib.Second_Type ((Item.Dos_Time and 16#001F#) * 2)));
   begin
      if Item.Has_Owner then
         Backup.Platform.Apply_Owner (Path, Item.Owner_UID, Item.Owner_GID);
      end if;

      Apply_Xattrs (Path, Item.Xattr_Blob);

      --  The file type is there too, so this also applies a mode without any permission.
      if Shift_Right (Item.External_Attrs, 16) /= 0 then
         Backup.Platform.Apply_Mode (Path, Mode_Value);
      end if;

      GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp
        (Path, Modified);
   exception
      when others =>
         null;
   end Apply_File_Metadata;

   function Counter_Text (Value : Natural) return String is
      Image : constant String := Natural'Image (Value);
   begin
      return Image (Image'First + 1 .. Image'Last);
   end Counter_Text;

   function Unique_Rename_Path (Path : String) return String is
   begin
      for Counter in Natural range 0 .. 10_000 loop
         declare
            Candidate : constant String :=
              Path & ".existing." & Counter_Text (Counter);
         begin
            if not Ada.Directories.Exists (Candidate) then
               return Candidate;
            end if;
         end;
      end loop;
      return Path & ".existing.overflow";
   end Unique_Rename_Path;

   function Unique_Temp_Path
     (Base   : String;
      Suffix : String)
      return String
   is
   begin
      for Counter in Natural range 0 .. 10_000 loop
         declare
            Candidate : constant String :=
              Base & Suffix & "." & Counter_Text (Counter);
         begin
            if not Ada.Directories.Exists (Candidate) then
               return Candidate;
            end if;
         end;
      end loop;

      return Base & Suffix & ".overflow";
   end Unique_Temp_Path;

   --  The files written by this run, by the name of their hard link group: the
   --  recorded first name, or the file's own name.
   type Written_File is record
      Destination : Unbounded_String;
      Crc32       : Unsigned_32;
      Size        : Unsigned_64;
      --  Archive path of an assembled file that is not complete yet, or empty.
      Assembled   : Unbounded_String;
   end record;

   package Written_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Written_File);

   function Link_Group (Item : Backup.Verify.Verified_Entry) return String is
     (To_String
        (if Length (Item.Hard_Link) > 0 then Item.Hard_Link else Item.Archive_Path));

   --  Make Dest another name of a file that this run wrote. False when there is
   --  none or the file system has no hard links: the content is then written.
   function Restore_As_Link
     (Written : Written_Maps.Map;
      Item    : Backup.Verify.Verified_Entry;
      Dest    : String) return Boolean
   is
      Position : constant Written_Maps.Cursor := Written.Find (Link_Group (Item));
   begin
      if not Written_Maps.Has_Element (Position) then
         return False;
      end if;
      declare
         First : constant Written_File := Written_Maps.Element (Position);
      begin
         if First.Crc32 /= Item.Crc32 or else First.Size /= Item.Uncompressed_Size then
            return False;
         end if;
         Ada.Directories.Create_Path (Parent_Directory (Dest));
         return Hostkit.Fs.Create_Hard_Link (To_String (First.Destination), Dest);
      end;
   end Restore_As_Link;

   --  Writes a file and leaves long runs of zeros as holes, so that a sparse
   --  file does not grow to its full size on disk.
   Hole_Size  : constant := 4_096;
   Zero_Block : constant Stream_Element_Array (1 .. Hole_Size) := [others => 0];

   type Sparse_Writer is record
      Block : Stream_Element_Array (1 .. 16 * Hole_Size);
      Used  : Stream_Element_Offset := 0;
      --  Where Block goes in the file.
      Start : Ada.Streams.Stream_IO.Positive_Count := 1;
      --  The file ends in a hole that is not part of its size yet.
      Open_Hole : Boolean := False;
   end record;

   procedure Flush (Writer : in out Sparse_Writer; File : File_Type) is
      First : Stream_Element_Offset := 1;
      Last  : Stream_Element_Offset;
   begin
      while First <= Writer.Used loop
         Last := Stream_Element_Offset'Min (First + Hole_Size - 1, Writer.Used);
         Writer.Open_Hole := Writer.Block (First .. Last) = Zero_Block;
         if not Writer.Open_Hole then
            --  Write up to the next hole in one call.
            while Last < Writer.Used
              and then Writer.Block
                (Last + 1 .. Stream_Element_Offset'Min (Last + Hole_Size, Writer.Used)) /= Zero_Block
            loop
               Last := Stream_Element_Offset'Min (Last + Hole_Size, Writer.Used);
            end loop;
            Write (File, Writer.Block (First .. Last),
                   Writer.Start + Ada.Streams.Stream_IO.Count (First - 1));
         end if;
         First := Last + 1;
      end loop;
      Writer.Start := Writer.Start + Ada.Streams.Stream_IO.Count (Writer.Used);
      Writer.Used := 0;
   end Flush;

   procedure Put (Writer : in out Sparse_Writer; File : File_Type; Bytes : Stream_Element_Array) is
      Next  : Stream_Element_Offset := Bytes'First;
      Count : Stream_Element_Offset;
   begin
      while Next <= Bytes'Last loop
         Count := Stream_Element_Offset'Min (Writer.Block'Last - Writer.Used, Bytes'Last - Next + 1);
         Writer.Block (Writer.Used + 1 .. Writer.Used + Count) := Bytes (Next .. Next + Count - 1);
         Writer.Used := Writer.Used + Count;
         Next := Next + Count;
         if Writer.Used = Writer.Block'Last then
            Flush (Writer, File);
         end if;
      end loop;
   end Put;

   procedure Finish (Writer : in out Sparse_Writer; File : File_Type) is
   begin
      Flush (Writer, File);
      if Writer.Open_Hole then
         Write (File, Zero_Block (1 .. 1), Writer.Start - 1);
      end if;
   end Finish;

   --  Files that several archive entries are put together for. They exist under
   --  their final names, but are complete only when every archive was read.
   package Name_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);

   type Pending_File is record
      Item        : Backup.Verify.Verified_Entry;
      Destination : Unbounded_String;
      --  Hard links made to it meanwhile.
      Links       : Name_Vectors.Vector;
   end record;

   package Pending_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Pending_File);

   procedure Discard (Pending : in out Pending_Maps.Map) is
   begin
      for File of Pending loop
         Remove_Partial_File (To_String (File.Destination));
         for Name of File.Links loop
            Remove_Partial_File (Name);
         end loop;
      end loop;
      Pending.Clear;
   end Discard;

   --  Create Dest for content that only the owner may read as such from the
   --  start. Its mode is set at the end.
   procedure Create_Destination
     (File : in out File_Type;
      Dest : String;
      Item : Backup.Verify.Verified_Entry)
   is
   begin
      if Shift_Right (Item.External_Attrs, 16) /= 0
        and then (Shift_Right (Item.External_Attrs, 16) and 8#077#) = 0
        and then not Ada.Directories.Exists (Dest)
        and then not Backup.Private_Files.Reserve (Dest)
      then
         raise Use_Error;
      end if;
      Create (File, Out_File, Dest, Form => "shared=no");
   end Create_Destination;

   --  Create an assembled file with its final size and without content.
   procedure Start_Assembled
     (Pending : in out Pending_Maps.Map;
      Written : in out Written_Maps.Map;
      Item    : Backup.Verify.Verified_Entry;
      Dest    : String)
   is
      File : File_Type;
   begin
      Ada.Directories.Create_Path (Parent_Directory (Dest));
      Create_Destination (File, Dest, Item);
      --  Known before anything can fail, so that the file is removed then.
      Pending.Insert (To_String (Item.Archive_Path), (Item, To_Unbounded_String (Dest), others => <>));
      Write (File, Zero_Block (1 .. 1), Ada.Streams.Stream_IO.Count (Item.Uncompressed_Size));
      Close (File);
      if not Written.Contains (Link_Group (Item)) then
         Written.Insert
           (Link_Group (Item),
            (To_Unbounded_String (Dest), Item.Crc32, Item.Uncompressed_Size, Item.Archive_Path));
      end if;
   exception
      when others =>
         if Is_Open (File) then
            Close (File);
         end if;
         raise;
   end Start_Assembled;

   --  Decode one archive entry and write its blocks to the assembled files.
   procedure Write_Fragments
     (Data       : Image;
      Source     : Backup.Deltas.Fragment_Source;
      Pending    : Pending_Maps.Map;
      Diagnostic : out Unbounded_String;
      Ok         : out Boolean)
   is
      Stored   : Backup.Verify.Verified_Entry renames Source.Stored;
      Name     : constant String := To_String (Stored.Archive_Path);
      First    : Stream_Element_Offset;
      Crc      : Unsigned_32;
      Size     : Unsigned_64;
      Result   : Decode_Status;
      Position : Unsigned_64 := 0;
      --  Fragments before this one are complete.
      Next     : Positive := Source.Fragments.First_Index;
      Output   : File_Type;
      Opened   : Unbounded_String;

      procedure Write_Range (Path : Unbounded_String; Target : Unsigned_64; Bytes : Stream_Element_Array) is
         Writer : Sparse_Writer;
      begin
         if Opened /= Path then
            if Is_Open (Output) then
               Close (Output);
            end if;
            Open (Output, Append_File, To_String (Pending.Element (To_String (Path)).Destination),
                  Form => "shared=no");
            Set_Mode (Output, Out_File);
            Opened := Path;
         end if;
         Writer.Start := Ada.Streams.Stream_IO.Count (Target) + 1;
         Put (Writer, Output, Bytes);
         Flush (Writer, Output);
      end Write_Range;

      procedure Distribute (Bytes : Stream_Element_Array) is
         Past : constant Unsigned_64 := Position + Bytes'Length;
      begin
         for Number in Next .. Source.Fragments.Last_Index loop
            declare
               Part : Backup.Deltas.Fragment renames Source.Fragments.Constant_Reference (Number);
               From : constant Unsigned_64 := Unsigned_64'Max (Part.Offset, Position);
               To   : constant Unsigned_64 := Unsigned_64'Min (Part.Offset + Part.Length, Past);
            begin
               exit when Part.Offset >= Past;
               if From < To and then Pending.Contains (To_String (Part.Path)) then
                  Write_Range
                    (Part.Path, Part.Target + (From - Part.Offset),
                     Bytes
                       (Bytes'First + Stream_Element_Offset (From - Position)
                        .. Bytes'First + Stream_Element_Offset (To - Position) - 1));
               end if;
               if Number = Next and then Part.Offset + Part.Length <= Past then
                  Next := Next + 1;
               end if;
            end;
         end loop;
         Position := Past;
      end Distribute;

      --  The decoder passes on small pieces. Collect them, to write less often and
      --  to see long runs of zeros.
      Buffer : Stream_Element_Array (1 .. 16 * Hole_Size);
      Used   : Stream_Element_Offset := 0;

      procedure Consume (Bytes : Stream_Element_Array) is
         From  : Stream_Element_Offset := Bytes'First;
         Count : Stream_Element_Offset;
      begin
         while From <= Bytes'Last loop
            Count := Stream_Element_Offset'Min (Buffer'Last - Used, Bytes'Last - From + 1);
            Buffer (Used + 1 .. Used + Count) := Bytes (From .. From + Count - 1);
            Used := Used + Count;
            From := From + Count;
            if Used = Buffer'Last then
               Distribute (Buffer);
               Used := 0;
            end if;
         end loop;
      end Consume;
   begin
      Ok := False;
      if not Local_Payload_First (Data, Stored, First)
        or else (U16_At (Data, Stream_Element_Offset (Stored.Local_Offset) + 6) and 1) /= 0
      then
         Diagnostic := To_Unbounded_String ("local payload could not be located for " & Name);
         return;
      end if;
      Decode
        (Data,
         (First             => First,
          Compressed_Size   => Stored.Compressed_Size,
          Uncompressed_Size => Stored.Uncompressed_Size,
          Method            => Stored.Method,
          AES_Strength      => 0,
          Flags             => U16_At (Data, Stream_Element_Offset (Stored.Local_Offset) + 6),
          Crc32             => Stored.Crc32,
          Dos_Time          => Stored.Dos_Time),
         "", Consume'Access, Crc, Size, Result);
      if Used > 0 then
         Distribute (Buffer (1 .. Used));
      end if;
      if Is_Open (Output) then
         Close (Output);
      end if;
      Ok := Result = Decode_Ok and then Crc = Stored.Crc32 and then Size = Stored.Uncompressed_Size;
      if not Ok then
         Diagnostic := To_Unbounded_String ("restored payload CRC32 or size mismatch for " & Name);
      end if;
   exception
      when Error : others =>
         if Is_Open (Output) then
            Close (Output);
         end if;
         Diagnostic := To_Unbounded_String
           ("failed to restore blocks of " & Name & ": " & Ada.Exceptions.Exception_Message (Error));
         Ok := False;
   end Write_Fragments;

   function Selected_For_Restore
     (Config       : Backup.CLI.Configuration;
      Archive_Path : String)
      return Boolean
   is
      Included : Boolean := Config.Restore_Only.Is_Empty;
   begin
      for Filter of Config.Restore_Only loop
         if Backup.Restore_Syntax.Path_Matches_Filter (Filter, Archive_Path) then
            Included := True;
         end if;
      end loop;

      if not Included then
         return False;
      end if;

      for Filter of Config.Restore_Exclude loop
         if Backup.Restore_Syntax.Path_Matches_Filter (Filter, Archive_Path) then
            return False;
         end if;
      end loop;

      return True;
   end Selected_For_Restore;

   --  The files to restore from an archive with the given entries.
   function Targets_Of
     (Layer   : access constant Backup.Deltas.Layer;
      Entries : Backup.Verify.Entry_Vectors.Vector) return Backup.Verify.Entry_Vectors.Vector
   is
      Result : Backup.Verify.Entry_Vectors.Vector;
   begin
      if Layer = null then
         return Entries;
      end if;
      for Stored of Entries loop
         if Layer.Targets.Contains (To_String (Stored.Archive_Path)) then
            Result.Append (Layer.Targets.Element (To_String (Stored.Archive_Path)));
         end if;
      end loop;
      for Item of Layer.Assembled loop
         Result.Append (Item);
      end loop;
      return Result;
   end Targets_Of;

   --  Restore from one archive. With a Layer, restore only what it lists
   --  and ignore the rest. Without one, an archive with an index is verified but left
   --  for the caller to restore through its chain: Is_Delta is then True.
   function Extract_One
     (Config     : Backup.CLI.Configuration;
      Layer      : access constant Backup.Deltas.Layer;
      Written    : in out Written_Maps.Map;
      Pending    : in out Pending_Maps.Map;
      Is_Delta   : out Boolean;
      Report     : out Restore_Report;
      Diagnostic : out Unbounded_String)
      return Restore_Status
   is
      Verify_Status : Backup.Verify.Verify_Status;
      Disk_Starts   : Backup.Zip_Images.Disk_Start_Vectors.Vector;
      Read_Ok       : Boolean := False;
      Output_Dir    : constant String := To_String (Config.Output_Dir);
      Archive_Name  : constant String := To_String (Config.Output_Path);
      Work_Archive  : Unbounded_String := To_Unbounded_String (Archive_Name);
      Temporary_Work_Archive : Boolean := False;
      Output_Path_Unsafe : Boolean := False;
      Output_Path_Diag   : Unbounded_String := Null_Unbounded_String;
      Zip_Password       : Unbounded_String := Null_Unbounded_String;

      procedure Cleanup_Temporary is
      begin
         if Temporary_Work_Archive then
            Delete_If_Exists (To_String (Work_Archive));
            Temporary_Work_Archive := False;
         end if;
      end Cleanup_Temporary;

      --  Make Dest from an earlier file, or start it if it has to be assembled.
      --  False if its content is an entry of this archive.
      function Made_Otherwise (Item : Backup.Verify.Verified_Entry; Dest : String) return Boolean is
      begin
         if Restore_As_Link (Written, Item, Dest) then
            declare
               First : constant Written_File := Written.Element (Link_Group (Item));
            begin
               if Length (First.Assembled) > 0 then
                  Pending.Reference (To_String (First.Assembled)).Links.Append (Dest);
               end if;
            end;
            return True;
         elsif Layer /= null and then Layer.Assembled.Contains (To_String (Item.Archive_Path)) then
            Start_Assembled (Pending, Written, Item, Dest);
            return True;
         end if;
         return False;
      end Made_Otherwise;
   begin
      Report := (Status       => Restore_Internal_Error,
                 Dry_Run      => Config.Dry_Run,
                 Archive_Path => Config.Output_Path,
                 Output_Dir   => Config.Output_Dir,
                 Items        => Item_Vectors.Empty_Vector,
                 Verify       => (Status       => Backup.Verify.Verify_Malformed_Zip,
                                  Entries      => Backup.Verify.Entry_Vectors.Empty_Vector,
                                  Has_Zip64    => False,
                                  Has_Manifest => False,
                                  Manifest_OK  => False));
      Diagnostic := Null_Unbounded_String;
      Is_Delta := False;

      if Backup.Encryption.Is_Encrypted (Archive_Name) then
         declare
            Envelope_Status : Backup.Encryption.Envelope_Status;
         begin
            Work_Archive := To_Unbounded_String
              (Unique_Temp_Path (Archive_Name, ".phase19-decrypted.zip"));
            Envelope_Status := Backup.Encryption.Decrypt_File
              (Archive_Name, To_String (Work_Archive),
               Config.Password, Diagnostic);
            if Envelope_Status /= Backup.Encryption.Envelope_Ok then
               if Length (Diagnostic) = 0 then
                  Diagnostic := To_Unbounded_String
                    (Backup.Encryption.Status_Text (Envelope_Status));
               end if;
               Report.Status := Restore_Verify_Failed;
               Cleanup_Temporary;
               return Restore_Verify_Failed;
            end if;
            Temporary_Work_Archive := True;
         end;
      end if;

      if Config.Password.Kind /= Backup.Encryption.Password_None then
         declare
            Password_Status : constant Backup.Encryption.Envelope_Status :=
              Backup.Encryption.Resolve_Password
                (Config.Password, Zip_Password, Diagnostic);
         begin
            if Password_Status /= Backup.Encryption.Envelope_Ok then
               Report.Status := Restore_Verify_Failed;
               Cleanup_Temporary;
               return Restore_Verify_Failed;
            end if;
         end;
      end if;

      Verify_Status := Backup.Verify.Verify_Archive
        (To_String (Work_Archive), To_String (Zip_Password),
         Report.Verify, Diagnostic);
      if Verify_Status /= Backup.Verify.Verify_Ok then
         if Temporary_Work_Archive then
            Delete_If_Exists (To_String (Work_Archive));
         end if;
         Report.Status := Restore_Verify_Failed;
         Cleanup_Temporary;
         return Restore_Verify_Failed;
      end if;

      if Layer = null
        and then
          (for some Item of Report.Verify.Entries =>
             To_String (Item.Archive_Path) = Backup.Deltas.Index_Path)
      then
         Is_Delta := True;
         Report.Status := Restore_Ok;
         Cleanup_Temporary;
         return Restore_Ok;
      end if;

      Output_Path_Unsafe := Existing_Component_Is_Symlink
        (Output_Dir, Output_Path_Diag);

      if Output_Path_Unsafe and then not Config.Dry_Run then
         Diagnostic := To_Unbounded_String
           ("--output-dir path is unsafe: " & To_String (Output_Path_Diag));
         Report.Status := Restore_Target_Error;
         Cleanup_Temporary;
         return Restore_Target_Error;
      end if;

      if not Config.Dry_Run then
         begin
            if Ada.Directories.Exists (Output_Dir) then
               if Ada.Directories.Kind (Output_Dir) /= Ada.Directories.Directory then
                  Diagnostic := To_Unbounded_String
                    ("--output-dir is not a directory: " & Output_Dir);
                  Report.Status := Restore_Target_Error;
                  Cleanup_Temporary;
                  return Restore_Target_Error;
               end if;
            else
               Ada.Directories.Create_Path (Output_Dir);
            end if;
         exception
            when others =>
               Diagnostic := To_Unbounded_String
                 ("could not create or inspect --output-dir: " & Output_Dir);
               Report.Status := Restore_Target_Error;
               Cleanup_Temporary;
               return Restore_Target_Error;
         end;
      end if;

      declare
         Data : Image;
      begin
         Data.Open (To_String (Work_Archive), Disk_Starts, Diagnostic, Read_Ok);
         if not Read_Ok then
            if Length (Diagnostic) = 0 then
               Diagnostic := To_Unbounded_String ("archive read failed");
            end if;
            Report.Status := Restore_Read_Error;
            Cleanup_Temporary;
            return Restore_Read_Error;
         end if;

         for Item of Targets_Of (Layer, Report.Verify.Entries) loop
            if Item.Kind /= Backup.Verify.Entry_Manifest
              and then not Selected_For_Restore
                (Config, To_String (Item.Archive_Path))
            then
               Report.Items.Append
                 (Restore_Item'(Archive_Path => Item.Archive_Path,
                   Kind         => Item.Kind,
                   Action       => Backup.Restore_Syntax.Report_Action (Action_Skip, Config.Dry_Run),
                   Destination  => To_Unbounded_String
                     (Destination_Path (Output_Dir, To_String (Item.Archive_Path))),
                   Reason       => To_Unbounded_String
                     ("not selected by restore filters")));
            else

               if Item.Kind = Backup.Verify.Entry_Manifest then
                  Report.Items.Append
                    (Restore_Item'(Archive_Path => Item.Archive_Path,
                      Kind         => Item.Kind,
                      Action       => Backup.Restore_Syntax.Report_Action (Action_Skip, Config.Dry_Run),
                      Destination  => Null_Unbounded_String,
                      Reason       => To_Unbounded_String ("manifest metadata is validated but not restored")));
               elsif Item.Kind = Backup.Verify.Entry_Directory then
                  declare
                     Dest : constant String := Destination_Path
                       (Output_Dir, To_String (Item.Archive_Path));
                  begin
                     if Config.Dry_Run and then Output_Path_Unsafe then
                        Diagnostic := To_Unbounded_String
                          ("--output-dir path is unsafe: " & To_String (Output_Path_Diag));
                        Report.Items.Append
                          (Restore_Item'(Archive_Path => Item.Archive_Path,
                            Kind         => Item.Kind,
                            Action       => Action_Would_Reject,
                            Destination  => To_Unbounded_String (Dest),
                            Reason       => Diagnostic));
                     elsif Existing_Ancestor_Is_Symlink
                       (Output_Dir, To_String (Item.Archive_Path), Diagnostic)
                     then
                        Report.Items.Append
                          (Restore_Item'(Archive_Path => Item.Archive_Path,
                            Kind         => Item.Kind,
                            Action       => Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                            Destination  => To_Unbounded_String (Dest),
                            Reason       => Diagnostic));
                        if not Config.Dry_Run then
                           Report.Status := Restore_Target_Error;
                           Cleanup_Temporary;
                           return Restore_Target_Error;
                        end if;
                     elsif Ada.Directories.Exists (Dest) then
                        if Ada.Directories.Kind (Dest) = Ada.Directories.Directory
                          and then not Is_Symbolic_Link (Dest)
                        then
                           Report.Items.Append
                             (Restore_Item'(Archive_Path => Item.Archive_Path,
                               Kind         => Item.Kind,
                               Action       => Backup.Restore_Syntax.Report_Action (Action_Skip, Config.Dry_Run),
                               Destination  => To_Unbounded_String (Dest),
                               Reason       => To_Unbounded_String ("directory already exists")));
                        else
                           Diagnostic := To_Unbounded_String
                             ("destination cannot be created as a directory: " & Dest);
                           Report.Items.Append
                             (Restore_Item'(Archive_Path => Item.Archive_Path,
                               Kind         => Item.Kind,
                               Action       => Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                               Destination  => To_Unbounded_String (Dest),
                               Reason       => Diagnostic));
                           if not Config.Dry_Run then
                              Report.Status := Restore_Existing_Path;
                              Cleanup_Temporary;
                              return Restore_Existing_Path;
                           end if;
                        end if;
                     else
                        Report.Items.Append
                          (Restore_Item'(Archive_Path => Item.Archive_Path,
                            Kind         => Item.Kind,
                            Action       => Backup.Restore_Syntax.Report_Action (Action_Restore, Config.Dry_Run),
                            Destination  => To_Unbounded_String (Dest),
                            Reason       => Null_Unbounded_String));
                        if not Config.Dry_Run then
                           Ada.Directories.Create_Path (Dest);
                        end if;
                     end if;
                  end;
               elsif Item.Kind = Backup.Verify.Entry_Symlink then
                  declare
                     Dest : constant String := Destination_Path
                       (Output_Dir, To_String (Item.Archive_Path));
                     Target : constant String := To_String (Item.Link_Target);
                  begin
                     if Config.Symlinks = Backup.CLI.Symlinks_Skip then
                        Report.Items.Append
                          (Restore_Item'(Archive_Path => Item.Archive_Path,
                            Kind         => Item.Kind,
                            Action       => Backup.Restore_Syntax.Report_Action (Action_Skip, Config.Dry_Run),
                            Destination  => To_Unbounded_String (Dest),
                            Reason       => To_Unbounded_String ("symlink restoration skipped by default")));
                     elsif not Backup.Restore_Syntax.Symlink_Target_Is_Safe (Target) then
                        Diagnostic := To_Unbounded_String
                          ("unsafe symlink target for " & To_String (Item.Archive_Path) & ": " & Target);
                        Report.Items.Append
                          (Restore_Item'(Archive_Path => Item.Archive_Path,
                            Kind         => Item.Kind,
                            Action       => Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                            Destination  => To_Unbounded_String (Dest),
                            Reason       => Diagnostic));
                        if not Config.Dry_Run then
                           Report.Status := Restore_Unsafe_Symlink;
                           Cleanup_Temporary;
                           return Restore_Unsafe_Symlink;
                        end if;
                     else
                        declare
                           Parent : constant String := Parent_Directory (Dest);
                           Can_Write : Boolean := True;
                        begin
                           if Existing_Ancestor_Is_Symlink
                             (Output_Dir, To_String (Item.Archive_Path), Diagnostic)
                           then
                              Can_Write := False;
                              Report.Items.Append
                                (Restore_Item'(Archive_Path => Item.Archive_Path,
                                  Kind         => Item.Kind,
                                  Action       => Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                                  Destination  => To_Unbounded_String (Dest),
                                  Reason       => Diagnostic));
                              if not Config.Dry_Run then
                                 Report.Status := Restore_Target_Error;
                                 Cleanup_Temporary;
                                 return Restore_Target_Error;
                              end if;
                           elsif Ada.Directories.Exists (Dest) then
                              case Config.Restore_Conflict is
                                 when Backup.CLI.Conflict_Skip =>
                                    Can_Write := False;
                                    Diagnostic := To_Unbounded_String
                                      ("destination already exists: " & Dest);
                                    Report.Items.Append
                                      (Restore_Item'(Archive_Path => Item.Archive_Path,
                                        Kind         => Item.Kind,
                                        Action =>
                                           Backup.Restore_Syntax.Report_Action (Action_Skip, Config.Dry_Run),
                                        Destination  => To_Unbounded_String (Dest),
                                        Reason       => Diagnostic));
                                 when Backup.CLI.Conflict_Rename =>
                                    declare
                                       Renamed_To : constant String := Unique_Rename_Path (Dest);
                                    begin
                                       Report.Items.Append
                                         (Restore_Item'(Archive_Path => Item.Archive_Path,
                                           Kind         => Item.Kind,
                                           Action =>
                                              Backup.Restore_Syntax.Report_Action (Action_Restore, Config.Dry_Run),
                                           Destination  => To_Unbounded_String (Dest),
                                           Reason       => To_Unbounded_String
                                             ("existing destination renamed to " & Renamed_To)));
                                       if not Config.Dry_Run then
                                          Ada.Directories.Rename (Dest, Renamed_To);
                                       end if;
                                    end;
                                 when others =>
                                    Can_Write := False;
                                    Diagnostic := To_Unbounded_String
                                      ("destination already exists: " & Dest);
                                    Report.Items.Append
                                      (Restore_Item'(Archive_Path => Item.Archive_Path,
                                        Kind         => Item.Kind,
                                        Action =>
                                           Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                                        Destination  => To_Unbounded_String (Dest),
                                        Reason       => Diagnostic));
                                    if not Config.Dry_Run then
                                       Report.Status := Restore_Existing_Path;
                                       Cleanup_Temporary;
                                       return Restore_Existing_Path;
                                    end if;
                              end case;
                           else
                              Report.Items.Append
                                (Restore_Item'(Archive_Path => Item.Archive_Path,
                                  Kind         => Item.Kind,
                                  Action       => Backup.Restore_Syntax.Report_Action (Action_Restore, Config.Dry_Run),
                                  Destination  => To_Unbounded_String (Dest),
                                  Reason       => Null_Unbounded_String));
                           end if;

                           if Can_Write and then not Config.Dry_Run then
                              Ada.Directories.Create_Path (Parent);
                              if not Backup.Platform.Create_Symlink (Target, Dest) then
                                 Diagnostic := To_Unbounded_String
                                   ("symlink restoration failed: " & To_String (Item.Archive_Path));
                                 Report.Status := Restore_Unsupported_Symlink;
                                 Cleanup_Temporary;
                                 return Restore_Unsupported_Symlink;
                              end if;
                           end if;
                        end;
                     end if;
                  end;
               else
                  declare
                     Dest          : constant String := Destination_Path
                       (Output_Dir, To_String (Item.Archive_Path));
                     Parent        : constant String := Parent_Directory (Dest);
                     Payload_First : Stream_Element_Offset;
                     Output_File   : File_Type;
                     Writer        : Sparse_Writer;
                     Computed_Crc  : Unsigned_32 := 0;
                     Computed_Size : Unsigned_64 := 0;
                  begin
                     pragma Assert
                       (To_String (Item.Archive_Path)'Length > 0,
                        "restore item has a non-empty archive path");
                     if Config.Dry_Run and then Output_Path_Unsafe then
                        Diagnostic := To_Unbounded_String
                          ("--output-dir path is unsafe: " & To_String (Output_Path_Diag));
                        Report.Items.Append
                          (Restore_Item'(Archive_Path => Item.Archive_Path,
                            Kind         => Item.Kind,
                            Action       => Action_Would_Reject,
                            Destination  => To_Unbounded_String (Dest),
                            Reason       => Diagnostic));
                     elsif Existing_Ancestor_Is_Symlink
                       (Output_Dir, To_String (Item.Archive_Path), Diagnostic)
                     then
                        Report.Items.Append
                          (Restore_Item'(Archive_Path => Item.Archive_Path,
                            Kind         => Item.Kind,
                            Action       => Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                            Destination  => To_Unbounded_String (Dest),
                            Reason       => Diagnostic));
                        if not Config.Dry_Run then
                           Report.Status := Restore_Target_Error;
                           Cleanup_Temporary;
                           return Restore_Target_Error;
                        end if;
                     elsif Ada.Directories.Exists (Dest) then
                        case Config.Restore_Conflict is
                           when Backup.CLI.Conflict_Skip =>
                              Diagnostic := To_Unbounded_String
                                ("destination already exists: " & Dest);
                              Report.Items.Append
                                (Restore_Item'(Archive_Path => Item.Archive_Path,
                                  Kind         => Item.Kind,
                                  Action       => Backup.Restore_Syntax.Report_Action (Action_Skip, Config.Dry_Run),
                                  Destination  => To_Unbounded_String (Dest),
                                  Reason       => Diagnostic));

                           when Backup.CLI.Conflict_Overwrite =>
                              if Is_Symbolic_Link (Dest)
                                or else Ada.Directories.Kind (Dest)
                                  /= Ada.Directories.Ordinary_File
                              then
                                 Diagnostic := To_Unbounded_String
                                   ("destination cannot be overwritten safely: " & Dest);
                                 Report.Items.Append
                                   (Restore_Item'(Archive_Path => Item.Archive_Path,
                                     Kind         => Item.Kind,
                                     Action =>
                                        Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                                     Destination  => To_Unbounded_String (Dest),
                                     Reason       => Diagnostic));
                                 if not Config.Dry_Run then
                                    Report.Status := Restore_Existing_Path;
                                    Cleanup_Temporary;
                                    return Restore_Existing_Path;
                                 end if;
                              else
                                 Report.Items.Append
                                   (Restore_Item'(Archive_Path => Item.Archive_Path,
                                     Kind         => Item.Kind,
                                     Action =>
                                        Backup.Restore_Syntax.Report_Action (Action_Restore, Config.Dry_Run),
                                     Destination  => To_Unbounded_String (Dest),
                                     Reason       => To_Unbounded_String
                                       ("destination overwritten")));
                                 if not Config.Dry_Run then
                                    Ada.Directories.Delete_File (Dest);
                                 end if;
                              end if;

                           when Backup.CLI.Conflict_Rename =>
                              if Is_Symbolic_Link (Dest) then
                                 Diagnostic := To_Unbounded_String
                                   ("destination cannot be renamed safely: " & Dest);
                                 Report.Items.Append
                                   (Restore_Item'(Archive_Path => Item.Archive_Path,
                                     Kind         => Item.Kind,
                                     Action =>
                                        Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                                     Destination  => To_Unbounded_String (Dest),
                                     Reason       => Diagnostic));
                                 if not Config.Dry_Run then
                                    Report.Status := Restore_Existing_Path;
                                    Cleanup_Temporary;
                                    return Restore_Existing_Path;
                                 end if;
                              else
                                 declare
                                    Renamed_To : constant String := Unique_Rename_Path (Dest);
                                 begin
                                    Report.Items.Append
                                      (Restore_Item'(Archive_Path => Item.Archive_Path,
                                        Kind         => Item.Kind,
                                        Action =>
                                           Backup.Restore_Syntax.Report_Action (Action_Restore, Config.Dry_Run),
                                        Destination  => To_Unbounded_String (Dest),
                                        Reason       => To_Unbounded_String
                                          ("existing destination renamed to " & Renamed_To)));
                                    if not Config.Dry_Run then
                                       Ada.Directories.Rename (Dest, Renamed_To);
                                    end if;
                                 end;
                              end if;

                           when Backup.CLI.Conflict_Reject =>
                              Diagnostic := To_Unbounded_String
                                ("destination already exists: " & Dest);
                              Report.Items.Append
                                (Restore_Item'(Archive_Path => Item.Archive_Path,
                                  Kind         => Item.Kind,
                                  Action       => Backup.Restore_Syntax.Report_Action (Action_Reject, Config.Dry_Run),
                                  Destination  => To_Unbounded_String (Dest),
                                  Reason       => Diagnostic));
                              if not Config.Dry_Run then
                                 Report.Status := Restore_Existing_Path;
                                 Cleanup_Temporary;
                                 return Restore_Existing_Path;
                              end if;
                        end case;
                     else

                        Report.Items.Append
                          (Restore_Item'(Archive_Path => Item.Archive_Path,
                            Kind         => Item.Kind,
                            Action       => Backup.Restore_Syntax.Report_Action (Action_Restore, Config.Dry_Run),
                            Destination  => To_Unbounded_String (Dest),
                            Reason       => Null_Unbounded_String));
                     end if;

                     if not Config.Dry_Run
                       and then not Ada.Directories.Exists (Dest)
                       and then not Made_Otherwise (Item, Dest)
                     then
                        Ada.Directories.Create_Path (Parent);
                        if not Local_Payload_First (Data, Item, Payload_First) then
                           Diagnostic := To_Unbounded_String
                             ("local payload could not be located for " & To_String (Item.Archive_Path));
                           Report.Status := Restore_Read_Error;
                           Cleanup_Temporary;
                           return Restore_Read_Error;
                        end if;
                        Create_Destination (Output_File, Dest, Item);
                        declare
                           Name      : constant String := To_String (Item.Archive_Path);
                           Local     : constant Stream_Element_Offset :=
                             Stream_Element_Offset (Item.Local_Offset);
                           Flags     : constant Unsigned_16 := U16_At (Data, Local + 6);
                           Extra_First : constant Stream_Element_Offset :=
                             Local + 30 + Stream_Element_Offset (U16_At (Data, Local + 26));
                           AES_Entry : constant Boolean := U16_At (Data, Local + 8) = 99;
                           AES_Info  : constant AES_Extra_Info :=
                             Parse_AES_Extra (Data, Extra_First, Payload_First - 1);
                           Encrypted : constant Boolean := AES_Entry or else (Flags and 1) /= 0;
                           External  : constant Boolean := Zlib.Is_ZIP_External_Method (Item.Method);
                           Result    : Decode_Status;

                           procedure Consume (Bytes : Stream_Element_Array) is
                           begin
                              Put (Writer, Output_File, Bytes);
                           end Consume;

                           function Fail
                             (Message : String; Status : Restore_Status) return Restore_Status is
                           begin
                              Close (Output_File);
                              Remove_Partial_File (Dest);
                              Diagnostic := To_Unbounded_String (Message & " for " & Name);
                              Report.Status := Status;
                              Cleanup_Temporary;
                              return Status;
                           end Fail;
                        begin
                           if (AES_Entry
                               and then (not AES_Info.Valid or else AES_Info.Actual_Method /= Item.Method))
                             or else (Encrypted and then Length (Zip_Password) = 0)
                           then
                              return Fail
                                ((if AES_Entry then "AES ZIP payload cannot be extracted"
                                  else "encrypted ZIP payload cannot be extracted"),
                                 Restore_Read_Error);
                           end if;
                           Decode
                             (Data,
                              (First             => Payload_First,
                               Compressed_Size   => Item.Compressed_Size,
                               Uncompressed_Size => Item.Uncompressed_Size,
                               Method            => Item.Method,
                               AES_Strength      => (if AES_Entry then AES_Info.Strength else 0),
                               Flags             => Flags,
                               Crc32             => Item.Crc32,
                               Dos_Time          => Item.Dos_Time),
                              To_String (Zip_Password), Consume'Access,
                              Computed_Crc, Computed_Size, Result);
                           case Result is
                              when Decode_Ok =>
                                 null;
                              when Decode_Too_Short =>
                                 return Fail
                                   ((if AES_Entry then "AES ZIP payload cannot be extracted"
                                     else "encrypted ZIP payload cannot be extracted"),
                                    Restore_Read_Error);
                              when Decode_Wrong_Password =>
                                 return Fail
                                   ((if AES_Entry then "AES ZIP payload authentication failed"
                                     else "encrypted ZIP payload password check failed"),
                                    Restore_Crc_Mismatch);
                              when Decode_Corrupt =>
                                 return Fail
                                   ((if External then "external ZIP codec extraction failed"
                                     else "deflate payload extraction failed"),
                                    Restore_Deflate_Invalid);
                              when Decode_Unsupported =>
                                 return Fail
                                   ("unsupported method " & Decimal (Unsigned_64 (Item.Method))
                                    & " reached restore after verification",
                                    Restore_Internal_Error);
                           end case;
                        end;
                        Finish (Writer, Output_File);
                        Close (Output_File);

                        if Computed_Size /= Item.Uncompressed_Size
                          or else Computed_Crc /= Item.Crc32
                        then
                           Remove_Partial_File (Dest);
                           Diagnostic := To_Unbounded_String
                             ("restored payload CRC32 or size mismatch for " &
                              To_String (Item.Archive_Path));
                           Report.Status := Restore_Crc_Mismatch;
                           Cleanup_Temporary;
                           return Restore_Crc_Mismatch;
                        end if;

                        Apply_File_Metadata (Dest, Item);
                        if not Written.Contains (Link_Group (Item)) then
                           Written.Insert
                             (Link_Group (Item),
                              (To_Unbounded_String (Dest), Item.Crc32, Item.Uncompressed_Size, others => <>));
                        end if;
                     end if;
                  exception
                     when Error : others =>
                        if Is_Open (Output_File) then
                           Close (Output_File);
                        end if;
                        Remove_Partial_File (Dest);
                        Diagnostic := To_Unbounded_String
                          ("failed to restore " & To_String (Item.Archive_Path) &
                           ": " & Ada.Exceptions.Exception_Message (Error));
                        Report.Status := Restore_Write_Error;
                        Cleanup_Temporary;
                        return Restore_Write_Error;
                  end;
               end if;
            end if;
         end loop;

         if Layer /= null then
            for Source of Layer.Sources loop
               if (for some Part of Source.Fragments => Pending.Contains (To_String (Part.Path))) then
                  Write_Fragments (Data, Source, Pending, Diagnostic, Read_Ok);
                  if not Read_Ok then
                     Report.Status := Restore_Write_Error;
                     Cleanup_Temporary;
                     return Restore_Write_Error;
                  end if;
               end if;
            end loop;
         end if;
      end;

      Report.Status := Restore_Ok;
      Diagnostic := To_Unbounded_String ("archive extraction ok");
      Cleanup_Temporary;
      return Restore_Ok;
   exception
      when Error : others =>
         Diagnostic := To_Unbounded_String
           ("archive extraction failed: " &
            Ada.Exceptions.Exception_Name (Error) &
            (if Ada.Exceptions.Exception_Message (Error) = "" then ""
             else ": " & Ada.Exceptions.Exception_Message (Error)));
         Report.Status := Restore_Internal_Error;
         Cleanup_Temporary;
         return Restore_Internal_Error;
   end Extract_One;

   function Extract_Archive
     (Config     : Backup.CLI.Configuration;
      Report     : out Restore_Report;
      Diagnostic : out Unbounded_String)
      return Restore_Status
   is
      Is_Delta : Boolean;
      Status   : Restore_Status;
      Chain    : Backup.Deltas.Chain;
      Written  : Written_Maps.Map;
      Pending  : Pending_Maps.Map;
   begin
      Status := Extract_One (Config, null, Written, Pending, Is_Delta, Report, Diagnostic);
      if Status /= Restore_Ok or else not Is_Delta then
         return Status;
      end if;

      --  Check the whole chain before writing the first file.
      if not Backup.Deltas.Load_Chain
        (To_String (Config.Output_Path), Config.Password, Chain, Diagnostic)
      then
         Report.Status := Restore_Verify_Failed;
         return Restore_Verify_Failed;
      end if;

      for Number in Chain.Layers.First_Index .. Chain.Layers.Last_Index loop
         declare
            Layer        : aliased constant Backup.Deltas.Layer :=
              Chain.Layers.Element (Number);
            Layer_Config : Backup.CLI.Configuration := Config;
            Layer_Report : Restore_Report;
         begin
            if not (Layer.Targets.Is_Empty and then Layer.Sources.Is_Empty and then Layer.Assembled.Is_Empty) then
               Layer_Config.Output_Path := Layer.Archive_Path;
               Status := Extract_One
                 (Layer_Config, Layer'Access, Written, Pending, Is_Delta, Layer_Report, Diagnostic);
               Report.Items.Append (Layer_Report.Items);
               Report.Status := Status;
               if Status /= Restore_Ok then
                  Discard (Pending);
                  Diagnostic := Layer.Archive_Path & ": " & Diagnostic;
                  return Status;
               end if;
            end if;
         end;
      end loop;

      for Position in Pending.Iterate loop
         declare
            Path : constant String := Pending_Maps.Key (Position);
            File : Pending_File renames Pending.Constant_Reference (Position);
            Dest : constant String := To_String (File.Destination);
         begin
            if Unsigned_64 (Ada.Directories.Size (Dest)) /= File.Item.Uncompressed_Size
              or else Http_Client.Crypto.Digest_File_SHA256_Hex (Dest) /= Chain.Digests.Element (Path)
            then
               Report.Status := Restore_Crc_Mismatch;
               Diagnostic := To_Unbounded_String ("restored content does not match its SHA-256: " & Path);
               exit;
            end if;
            Apply_File_Metadata (Dest, File.Item);
         end;
      end loop;
      if Report.Status = Restore_Crc_Mismatch then
         Discard (Pending);
         return Report.Status;
      end if;
      Diagnostic := To_Unbounded_String ("archive extraction ok");
      return Restore_Ok;
   end Extract_Archive;

   function Kind_Name (Kind : Backup.Verify.Entry_Kind) return String is
   begin
      case Kind is
         when Backup.Verify.Entry_File => return "file";
         when Backup.Verify.Entry_Directory => return "directory";
         when Backup.Verify.Entry_Symlink => return "symlink";
         when Backup.Verify.Entry_Manifest => return "manifest";
      end case;
   end Kind_Name;

   function Action_Name (Action : Restore_Action) return String is
   begin
      return Backup.Restore_Syntax.Action_Name (Action);
   end Action_Name;

   procedure Build_Human_Report
     (Report : Restore_Report;
      Text   : out Unbounded_String)
   is
   begin
      Text := To_Unbounded_String ("backup extract" & ASCII.LF);
      Append (Text, "status: ");
      Append (Text, Status_Text (Report.Status));
      Append (Text, ASCII.LF);
      Append (Text, "archive: <configured-archive>" & ASCII.LF);
      Append (Text, "output-dir: <configured-output-dir>" & ASCII.LF);
      Append (Text, "dry-run: ");
      Append (Text, (if Report.Dry_Run then
                        "yes"
                     else
                        "no"));
      Append (Text, ASCII.LF);
      Append (Text, "restore entries:" & ASCII.LF);
      for Item of Report.Items loop
         Append (Text, "  ");
         Append (Text, Action_Name (Item.Action));
         Append (Text, " ");
         Append (Text, To_String (Item.Archive_Path));
         Append (Text, " kind=");
         Append (Text, Kind_Name (Item.Kind));
         if Length (Item.Destination) > 0 then
            Append (Text, " destination=<output-dir>/");
            Append (Text, To_String (Item.Archive_Path));
         end if;
         if Length (Item.Reason) > 0 then
            Append (Text, " reason=");
            Append (Text, To_String (Item.Reason));
         end if;
         Append (Text, ASCII.LF);
      end loop;
   end Build_Human_Report;

   procedure Build_JSON_Report
     (Report : Restore_Report;
      Text   : out Unbounded_String)
   is
      First : Boolean := True;
   begin
      Text := To_Unbounded_String ("{" & ASCII.LF);
      Append (Text, "  " & Q ("format") & ": " & Q ("backup-restore-v1") & "," & ASCII.LF);
      Append (Text, "  " & Q ("status") & ": " & Q (Status_Text (Report.Status)) & "," & ASCII.LF);
      Append (Text, "  " & Q ("dry_run") & ": ");
      Append (Text, (if Report.Dry_Run then
                        "true"
                     else
                        "false"));
      Append (Text, "," & ASCII.LF);
      Append (Text, "  " & Q ("archive_path") & ": " & Q ("<configured-archive>") & "," & ASCII.LF);
      Append (Text, "  " & Q ("output_dir") & ": " & Q ("<configured-output-dir>") & "," & ASCII.LF);
      Append (Text, "  " & Q ("zip64") & ": ");
      Append (Text, (if Report.Verify.Has_Zip64 then
                        "true"
                     else
                        "false"));
      Append (Text, "," & ASCII.LF);
      Append (Text, "  " & Q ("manifest") & ": ");
      Append (Text, (if Report.Verify.Has_Manifest then
                        Q ("ok")
                     else
                        Q ("absent")));
      Append (Text, "," & ASCII.LF);
      Append (Text, "  " & Q ("entries") & ": [" & ASCII.LF);
      for Item of Report.Items loop
         if First then
            First := False;
         else
            Append (Text, "," & ASCII.LF);
         end if;
         Append (Text, "    {" & Q ("archive_path") & ": " & Q (To_String (Item.Archive_Path)));
         Append (Text, ", " & Q ("kind") & ": " & Q (Kind_Name (Item.Kind)));
         Append (Text, ", " & Q ("action") & ": " & Q (Action_Name (Item.Action)));
         Append (Text, ", " & Q ("destination") & ": ");
         if Length (Item.Destination) > 0 then
            Append (Text, Q ("<output-dir>/" & To_String (Item.Archive_Path)));
         else
            Append (Text, "null");
         end if;
         Append (Text, ", " & Q ("reason") & ": ");
         if Length (Item.Reason) > 0 then
            Append (Text, Q (To_String (Item.Reason)));
         else
            Append (Text, "null");
         end if;
         Append (Text, "}");
      end loop;
      Append (Text, ASCII.LF & "  ]" & ASCII.LF & "}" & ASCII.LF);
   end Build_JSON_Report;
end Backup.Restore;
