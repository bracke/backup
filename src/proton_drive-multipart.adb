with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Backup.Platform;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Http_Client.Crypto;
with Project_Tools.Files;

package body Proton_Drive.Multipart is
   package FS renames Ada.Directories;
   package IO renames Ada.Streams.Stream_IO;
   use Ada.Strings.Unbounded;
   use type IO.Count;
   use type Ada.Streams.Stream_Element_Offset;

   function Part_Name (Hash : String; Number : Positive) return String is
     (Hash & "-" & Ada.Strings.Fixed.Trim (Number'Image, Ada.Strings.Both));

   function Restore
     (Destination : String;
      Fetch : not null access function
        (Leaf, Output : String; Limit : FS.File_Size) return SDK_Status;
      Diagnostic : in out Unbounded_String) return SDK_Status
   is
      use GNAT.OS_Lib;
      Temp : constant String := Destination & ".proton-assembly";
      Chunk : constant String := Destination & ".proton-chunk";
      Have_Chunk : Boolean := False;
      Output : File_Descriptor := Invalid_FD;
      Created : Boolean := False;
      Corrupt, Local_Error : exception;

      function Assemble (Path : String) return SDK_Status is
         Status : SDK_Status := Fetch (Marker, Path, 70);
         Closed : Boolean;
      begin
         if Status /= SDK_Ok then
            return Status;
         end if;
         Have_Chunk := True;
         if FS.Size (Path) not in 66 .. 70 then
            raise Corrupt;
         end if;
         declare
            Text : constant String := Project_Tools.Files.Read_Raw_File (Path);
            Hash : constant String := Text (1 .. 64);
            Count : Natural := 0;
            Buffer : Ada.Streams.Stream_Element_Array (1 .. 65_536);
            Last : Ada.Streams.Stream_Element_Offset;
         begin
            --  Canonical decimal count, bounded by the native 2 TiB limit.
            if (for some C of Hash => C not in '0' .. '9' | 'A' .. 'F' | 'a' .. 'f')
              or else Text (65) /= ' ' or else Text (66) not in '1' .. '9'
            then
               raise Corrupt;
            end if;
            for C of Text (66 .. Text'Last) loop
               if C not in '0' .. '9' then
                  raise Corrupt;
               end if;
               Count := Count * 10 + Character'Pos (C) - Character'Pos ('0');
            end loop;
            if Count > 65_536 then
               raise Corrupt;
            end if;
            FS.Delete_File (Path);
            Have_Chunk := False;
            Output := Create_New_File (Temp, Binary);
            Created := Output /= Invalid_FD;
            if not Created or else not Backup.Platform.Set_Permissions (Temp, 8#600#) then
               raise Local_Error;
            end if;
            for I in 1 .. Count loop
               Status := Fetch (Part_Name (Hash, I), Path, Part_Size);
               if Status /= SDK_Ok then
                  return Status;
               end if;
               Have_Chunk := True;
               declare
                  Part : IO.File_Type;
               begin
                  IO.Open (Part, IO.In_File, Path);
                  if IO.Size (Part) not in 1 .. Part_Size or else (I < Count and then IO.Size (Part) /= Part_Size) then
                     IO.Close (Part);
                     raise Corrupt;
                  end if;
                  while not IO.End_Of_File (Part) loop
                     IO.Read (Part, Buffer, Last);
                     if Last = 0 or else Write (Output, Buffer'Address, Integer (Last)) /= Integer (Last) then
                        raise Local_Error;
                     end if;
                  end loop;
                  IO.Close (Part);
               exception
                  when others =>
                     if IO.Is_Open (Part) then
                        IO.Close (Part);
                     end if;
                     raise;
               end;
               FS.Delete_File (Path);
               Have_Chunk := False;
            end loop;
            Close (Output, Closed);
            Output := Invalid_FD;
            if not Closed then
               raise Local_Error;
            elsif Http_Client.Crypto.Digest_File_SHA256_Hex (Temp) /= Hash then
               raise Corrupt;
            elsif not Hostkit.Fs.Move_Exclusive (Temp, Destination) then
               raise Local_Error;
            end if;
            Created := False;
            return SDK_Ok;
         end;
      end Assemble;

      procedure Cleanup is
         Removed : Boolean;
      begin
         if Output /= Invalid_FD then
            Close (Output);
         end if;
         if Created then
            Delete_File (Temp, Removed);
            if not Removed then
               Append (Diagnostic, " Could not remove " & Temp);
            end if;
         end if;
         if Have_Chunk then
            Delete_File (Chunk, Removed);
            if not Removed then
               Append (Diagnostic, " Could not remove " & Chunk);
            end if;
         end if;
      end Cleanup;

      Status : SDK_Status;
   begin
      if Destination = "" or else FS.Exists (Destination) or else Hostkit.Fs.Is_Link (Destination) then
         raise Local_Error;
      end if;
      if FS.Exists (Chunk) or else Hostkit.Fs.Is_Link (Chunk) then
         raise Local_Error;
      end if;
      Status := Assemble (Chunk);
      Cleanup;
      return Status;
   exception
      when Corrupt =>
         Diagnostic := To_Unbounded_String ("Invalid Proton multipart record, part length or archive checksum");
         Cleanup;
         return SDK_Content_Mismatch;
      when others =>
         Diagnostic := To_Unbounded_String ("Cannot assemble Proton archive. Use a new output in a private directory");
         Cleanup;
         return SDK_Invalid_Config;
   end Restore;
end Proton_Drive.Multipart;
