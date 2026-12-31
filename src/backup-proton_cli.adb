with Ada.Characters.Handling;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Backup.Path_Syntax;
with Backup.Platform;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Http_Client.Crypto;
with Project_Tools.Files;
with Project_Tools.JSON;
with Project_Tools.Processes;

package body Backup.Proton_CLI is
   package P renames Project_Tools.Processes;
   package FS renames Ada.Directories;
   package IO renames Ada.Streams.Stream_IO;
   use type FS.File_Size;
   use type FS.File_Kind;
   use type IO.Count;
   use type Ada.Streams.Stream_Element_Offset;

   function Executable return String is (P.Locate_Command ("proton-drive"));

   function Available (Diagnostic : out Unbounded_String) return Boolean is
   begin
      if Executable = "" then
         Diagnostic := To_Unbounded_String ("Install the official proton-drive CLI and add it to PATH");
         return False;
      end if;
      Diagnostic := Null_Unbounded_String;
      return True;
   end Available;

   function Login (Diagnostic : out Unbounded_String) return Boolean is
   begin
      if not Available (Diagnostic) then
         return False;
      elsif P.Run_Status ("Proton Drive login", FS.Current_Directory, Executable,
                          P.Arguments ([P.Argument ("auth"), P.Argument ("login")]), Quiet => True) /= 0
      then
         Diagnostic := To_Unbounded_String ("Proton Drive login failed. Check browser access and the OS keychain");
         return False;
      end if;
      return True;
   end Login;

   --  One closed, independently encrypted SDK file per part. Only publish
   --  the completion record once every part has been accepted.
   Part_Size : constant := 32 * 1024 * 1024;
   Marker : constant String := "backup-parts-v1";
   Reservation : constant String := "backup-upload-v1";
   function Digest (Path : String) return String renames Http_Client.Crypto.Digest_File_SHA256_Hex;

   function Part_Name (Hash : String; Number : Positive) return String is
     (Hash & "-" & Ada.Strings.Fixed.Trim (Number'Image, Ada.Strings.Both));

   procedure Copy_Part (Source, Target : IO.File_Type) is
      Buffer : Ada.Streams.Stream_Element_Array (1 .. 65_536);
      Last : Ada.Streams.Stream_Element_Offset;
   begin
      for Block in 1 .. Part_Size / Buffer'Length loop
         IO.Read (Source, Buffer, Last);
         IO.Write (Target, Buffer (1 .. Last));
         exit when Last < Buffer'Last;
      end loop;
   end Copy_Part;

   function Transfer
     (Action     : Operation;
      Folder     : String;
      Name       : String;
      Local      : String;
      Options    : Remote_Options;
      Diagnostic : out Unbounded_String;
      Retried    : access Natural := null) return Remote_Status
   is
      use P;
      Root : constant String := "/my-files";
      Parent : constant String := Root & Folder;
      Target : constant String := Parent & "/" & Name;
      Work : Ada.Strings.Unbounded.Unbounded_String;
      Failed : exception;
      Failure : Remote_Status := Remote_Copy_Failed;
      type Node_Kind is (Missing, Regular, Directory);
      Last_Info : Node_Kind := Missing;

      procedure Fail (Status : Remote_Status; Reason : String) with No_Return is
      begin
         Failure := Status;
         Diagnostic := To_Unbounded_String ("Proton Drive " & Reason);
         raise Failed;
      end Fail;

      function Command (Verb : String; Args : Argument_Items) return Boolean is
         List : Argument_Vectors.Vector :=
           Arguments ([Argument ("filesystem"), Argument (Verb), Argument ("--json")]);
      begin
         for Arg of Args loop
            List.Append (Arg);
         end loop;
         for Attempt in 0 .. Options.Retry_Count loop
            declare
               Result : constant Captured_Process := Capture_Command (Executable, List, Err_To_Out => True);
               Message : constant String := Ada.Characters.Handling.To_Lower (To_String (Result.Output));
               function Has (Text : String) return Boolean is (Ada.Strings.Fixed.Index (Message, Text) > 0);
            begin
               if Result.Status = 0 then
                  if Verb = "info" then
                     declare
                        Kind : constant String := Project_Tools.JSON.Object_Field_Value (Message, "type");
                     begin
                        if Kind = "file" then
                           Last_Info := Regular;
                        elsif Kind = "folder" then
                           Last_Info := Directory;
                        else
                           Fail (Remote_Read_Failed, "unsupported node metadata");
                        end if;
                     end;
                  end if;
                  return True;
               elsif Has ("node not found:") then
                  return False;
               elsif Has ("session") or else Has ("login") or else Has ("sign in") or else Has ("401") then
                  Fail (Remote_Authentication_Failed, "requires --proton-drive-login and an unlocked keychain");
               elsif Has ("429") or else Has ("rate limit") or else Has ("too many requests")
                 or else Has ("timed out") or else Has ("econnreset") or else Has ("503")
               then
                  if Attempt = Options.Retry_Count then
                     Fail (Remote_Timeout, Verb & " exhausted retries after a transient error");
                  end if;
                  if Retried /= null then
                     Retried.all := Retried.all + 1;
                  end if;
                  delay Duration (2 ** Natural'Min (Attempt, 5));
               else
                  Fail (Remote_Copy_Failed, Verb & " failed. Check proton-drive logs");
               end if;
            end;
         end loop;
         return False;
      end Command;

      function Kind (Path : String) return Node_Kind is
        (if Command ("info", [Argument (Path)]) then Last_Info else Missing);

      procedure Ensure_Folder (Base, Leaf : String) is
      begin
         case Kind (Base & "/" & Leaf) is
            when Directory => null;
            when Regular => Fail (Remote_Write_Failed, "a file blocks the requested folder");
            when Missing =>
               if not Command ("create-folder", [Argument (Base), Argument (Leaf)]) then
                  Fail (Remote_Not_Found, "parent folder not found");
               end if;
         end case;
      end Ensure_Folder;

      procedure Put (Path, Destination : String) is
      begin
         if not Command
           ("upload", [Argument ("-t"), Argument ("-f"), Argument ("create-new-revision"),
                       Argument ("-d"), Argument ("skip"), Argument (Path), Argument (Destination)])
         then
            Fail (Remote_Not_Found, "upload destination not found");
         end if;
      end Put;

      function Staged (Leaf : String) return String is (FS.Compose (To_String (Work), Leaf));

      procedure Upload_Parts is
         Hash : constant String := Digest (Local);
         Source, Part : IO.File_Type;
         Number : Positive := 1;
      begin
         if Hash'Length /= 64 then
            Fail (Remote_Read_Failed, "cannot hash source");
         end if;
         case Kind (Target) is
            when Missing =>
               if not Command ("create-folder", [Argument (Parent), Argument (Name)]) then
                  Fail (Remote_Not_Found, "parent folder not found");
               end if;
               Project_Tools.Files.Write_Raw_File (Staged (Reservation), "backup multipart archive");
               Put (Staged (Reservation), Target);
            when Directory =>
               if Kind (Target & "/" & Reservation) /= Regular then
                  Fail (Remote_Write_Failed, "refusing to upload parts into an unrelated folder");
               end if;
            when Regular =>
               Fail (Remote_Write_Failed, "choose a new archive name for multipart upload");
         end case;
         IO.Open (Source, IO.In_File, Local);
         while not IO.End_Of_File (Source) loop
            declare
               Leaf : constant String := Part_Name (Hash, Number);
               Path : constant String := Staged (Leaf);
            begin
               if Kind (Target & "/" & Leaf) = Regular then
                  IO.Set_Index (Source, IO.Index (Source) + IO.Count'Min (Part_Size, IO.Size (Source)
                                - IO.Index (Source) + 1));
               else
                  IO.Create (Part, IO.Out_File, Path);
                  Copy_Part (Source, Part);
                  IO.Close (Part);
                  Put (Path, Target);
                  FS.Delete_File (Path);
               end if;
               Number := Number + 1;
            end;
         end loop;
         IO.Close (Source);
         Project_Tools.Files.Write_Raw_File (Staged (Marker), Hash & Positive'Image (Number - 1));
         Put (Staged (Marker), Target);
      end Upload_Parts;

      procedure Assemble (Directory, Output : String) is
         Record_Path : constant String := FS.Compose (Directory, Marker);
         Part, Combined : IO.File_Type;
      begin
         if not FS.Exists (Record_Path) or else FS.Size (Record_Path) not in 66 .. 76 then
            Fail (Remote_Partial_Object, "multipart archive is incomplete");
         end if;
         declare
            Text : constant String := Project_Tools.Files.Read_Raw_File (Record_Path);
            Hash : constant String := Text (1 .. 64);
            Count : constant Positive := Positive'Value (Text (65 .. Text'Last));
         begin
            if (for some C of Hash => C not in '0' .. '9' | 'A' .. 'F' | 'a' .. 'f') then
               Fail (Remote_Verify_Failed, "invalid multipart checksum");
            end if;
            IO.Create (Combined, IO.Out_File, Output);
            for Number in 1 .. Count loop
               IO.Open (Part, IO.In_File, FS.Compose (Directory, Part_Name (Hash, Number)));
               if IO.Size (Part) not in 1 .. Part_Size or else (Number < Count and then IO.Size (Part) /= Part_Size)
               then
                  Fail (Remote_Partial_Object, "invalid part length");
               end if;
               Copy_Part (Part, Combined);
               IO.Close (Part);
            end loop;
            IO.Close (Combined);
            if Digest (Output) /= Hash then
               Fail (Remote_Verify_Failed, "multipart checksum mismatch");
            end if;
         end;
      end Assemble;

      procedure Publish (Source : String) is
         use GNAT.OS_Lib;
         Temp : constant String := Local & ".proton-download";
         FD : File_Descriptor;
         Ignored : Boolean;
      begin
         if not Backup.Platform.Set_Permissions (Source, 8#600#) then
            Fail (Remote_Write_Failed, "cannot protect download");
         end if;
         if Hostkit.Fs.Replace_File (Source, Local) then
            return;
         end if;
         --  A system temporary directory can be on a different filesystem.
         FD := Create_New_File (Temp, Binary);
         if FD = Invalid_FD then
            Fail (Remote_Write_Failed, "cannot reserve download destination");
         end if;
         Close (FD);
         begin
            if not Backup.Platform.Set_Permissions (Temp, 8#600#) then
               Fail (Remote_Write_Failed, "cannot protect download");
            end if;
            FS.Copy_File (Source, Temp);
            if not Hostkit.Fs.Replace_File (Temp, Local) then
               Fail (Remote_Write_Failed, "cannot publish download");
            end if;
         exception
            when others =>
               Delete_File (Temp, Ignored);
               raise;
         end;
      end Publish;

      procedure Cleanup is
      begin
         if Length (Work) > 0 then
            Project_Tools.Files.Delete_Tree (To_String (Work));
         end if;
      end Cleanup;

      procedure Validate (Leaf : String) is
      begin
         if not Backup.Path_Syntax.Safe_Object_Name (Leaf) or else Leaf (Leaf'First) = '-'
           or else Ada.Strings.Fixed.Index (Leaf, ":") > 0
         then
            Fail (Remote_Unsafe_Namespace, "unsafe path component");
         end if;
      end Validate;

      First : Positive := Root'Length + 2;
   begin
      Diagnostic := Null_Unbounded_String;
      Validate (Name);
      if Folder /= "" and then Folder (Folder'First) /= '/' then
         Fail (Remote_Unsafe_Namespace, "invalid folder");
      end if;
      for I in First .. Parent'Last + 1 loop
         if I > Parent'Last or else Parent (I) = '/' then
            Validate (Parent (First .. I - 1));
            First := I + 1;
         end if;
      end loop;
      if not Available (Diagnostic) then
         return Remote_Unsupported_Transport;
      end if;
      if Action /= Upload then
         case Kind (Target) is
            when Missing => Fail (Remote_Not_Found, "object not found");
            when Regular => null;
            when Directory =>
               if Kind (Target & "/" & Reservation) /= Regular then
                  Fail (Remote_Unsafe_Namespace, "refusing to use an unrelated folder as an archive");
               elsif Kind (Target & "/" & Marker) /= Regular then
                  Fail (Remote_Partial_Object, "multipart archive is incomplete");
               end if;
         end case;
      end if;
      if Action = Trash then
         if not Command ("trash", [Argument (Target)]) then
            Fail (Remote_Not_Found, "object not found");
         end if;
         return Remote_Ok;
      end if;
      Work := To_Unbounded_String (Hostkit.Fs.Create_Temporary_Directory ("backup-proton-"));
      if Length (Work) = 0 then
         Fail (Remote_Open_Failed, "cannot create private staging directory");
      end if;
      if Action = Upload then
         First := Root'Length + 2;
         for I in First .. Parent'Last + 1 loop
            if I > Parent'Last or else Parent (I) = '/' then
               Ensure_Folder (Parent (1 .. First - 2), Parent (First .. I - 1));
               First := I + 1;
            end if;
         end loop;
         if Options.Upload_Behavior = Upload_Resume_If_Supported and then FS.Size (Local) > Part_Size then
            Upload_Parts;
         elsif Kind (Target) = Directory then
            Fail (Remote_Write_Failed, "choose a new archive name or resume multipart upload");
         elsif FS.Simple_Name (Local) = Name then
            Put (FS.Full_Name (Local), Parent);
         else
            FS.Copy_File (Local, Staged (Name));
            Put (Staged (Name), Parent);
         end if;
      else
         if not Command ("download", [Argument ("-f"), Argument ("skip"), Argument ("-d"), Argument ("merge"),
                                      Argument (Target), Work])
         then
            Fail (Remote_Not_Found, "object not found");
         end if;
         if not FS.Exists (Staged (Name)) or else Hostkit.Fs.Is_Link (Staged (Name)) then
            Fail (Remote_Read_Failed, "download did not produce the requested object");
         elsif FS.Kind (Staged (Name)) = FS.Directory then
            Assemble (Staged (Name), Staged ("assembled.tmp"));
            Publish (Staged ("assembled.tmp"));
         else
            Publish (Staged (Name));
         end if;
      end if;
      Cleanup;
      return Remote_Ok;
   exception
      when Failed =>
         Cleanup;
         return Failure;
      when others =>
         Cleanup;
         Diagnostic := To_Unbounded_String ("Proton Drive local file or CLI operation failed");
         return Remote_Copy_Failed;
   end Transfer;
end Backup.Proton_CLI;
