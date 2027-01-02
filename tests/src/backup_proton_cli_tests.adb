with Ada.Command_Line;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Backup.Proton_CLI;
with Backup.Jobs;
with Backup.Remote;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Project_Tools.Files;

procedure Backup_Proton_CLI_Tests is
   use Ada.Command_Line;
   use Ada.Strings.Unbounded;
   use Backup.Remote;
   package FS renames Ada.Directories;
   package Env renames Ada.Environment_Variables;
   package Files renames Project_Tools.Files;
   package IO renames Ada.Streams.Stream_IO;
   use type FS.File_Kind;
   use type FS.File_Size;

   --  Run a private copy of this executable as proton-drive. Only the test
   --  process has it on PATH. An unexpected argument must fail the test.
   procedure Fixture is
      Root : constant String := Env.Value ("BACKUP_TEST_DRIVE");
      Verb : constant String := Argument (2);
      Last : constant String := Argument (Argument_Count);
      Prev : constant String := Argument (Argument_Count - 1);

      procedure Error (Text : String) is
      begin
         Ada.Text_IO.Put_Line (Text);
         Set_Exit_Status (Failure);
      end Error;
   begin
      if Argument (1) = "auth" and then Verb = "login" and then Argument_Count = 2 then
         Files.Write_Raw_File (Root & "/logged-in", "yes");
      elsif Argument (1) /= "filesystem" or else Argument (3) /= "--json" then
         Error ("invalid command");
      elsif Verb = "create-folder" then
         FS.Create_Directory (Root & Prev & "/" & Last);
      elsif Verb = "info" then
         Files.Write_Raw_File (Root & "/cli-info", "called");
         if not FS.Exists (Root & Last) then
            Error ("Node not found: " & Last);
         elsif FS.Kind (Root & Last) = FS.Directory then
            Ada.Text_IO.Put_Line ("{""type"":""folder""}");
         else
            Ada.Text_IO.Put_Line ("{""type"":""file""}");
         end if;
      elsif Verb = "upload" and then Argument (4) = "-t" and then Argument (6) = "create-new-revision" then
         if FS.Exists (Root & "/throttle") then
            FS.Delete_File (Root & "/throttle");
            Error ("429 Too Many Requests");
         elsif FS.Exists (Root & "/interrupt") and then FS.Simple_Name (Prev) = "backup-parts-v1" then
            FS.Delete_File (Root & "/interrupt");
            Error ("interrupted");
         elsif FS.Exists (Root & "/resume") and then FS.Simple_Name (Prev)'Length > 64 then
            Error ("completed part sent again");
         else
            FS.Copy_File (Prev, Root & Last & "/" & FS.Simple_Name (Prev));
         end if;
      elsif Verb = "download" then
         declare
            Src : constant String := Root & Prev;
            Dest : constant String := Last & "/" & FS.Simple_Name (Src);
         begin
            if not FS.Exists (Src) then
               Error ("Node not found: " & Prev);
            elsif FS.Kind (Src) = FS.Directory then
               Files.Copy_Filtered_Tree (Src, Dest, [], [], Quiet => True);
            else
               FS.Copy_File (Src, Dest);
            end if;
         end;
      elsif Verb = "trash" then
         FS.Rename (Root & Last, Root & "/trashed");
      else
         Error ("unexpected command");
      end if;
   end Fixture;

   procedure Exercise (Root : String) is
      Extension : constant String := (if GNAT.OS_Lib.Directory_Separator = '\' then ".exe" else "");
      Program : constant String := Root & "/proton-drive" & Extension;
      URL : constant String := "protondrive://my-files/Nightly copies/sub/target.zip";
      Source : constant String := Root & "/local.zip";
      Restore : constant String := Root & "/restored.zip";
      Options : Remote_Options;
      Report : Transfer_Report;
      Diagnostic : Unbounded_String;
      Inventory : Archive_Metadata_Vectors.Vector;
      Status : Remote_Status;

      procedure Expect (Actual : Remote_Status; Expected : Remote_Status := Remote_Ok) is
      begin
         if Actual /= Expected then
            raise Program_Error with Actual'Image & " expected " & Expected'Image & " " & To_String (Diagnostic);
         end if;
      end Expect;
   begin
      FS.Copy_File (Command_Name, Program);
      GNAT.OS_Lib.Set_Executable (Program);
      Env.Set ("BACKUP_TEST_DRIVE", Root);
      Env.Set ("PATH", Root);
      FS.Create_Directory (Root & "/my-files");
      pragma Assert (Backup.Proton_CLI.Login (Diagnostic) and then FS.Exists (Root & "/logged-in"));
      Files.Write_Raw_File (Source, "archive" & ASCII.NUL & "bytes");
      declare
         Direct : Remote_Options;
      begin
         Direct.Proton_Drive_Native_Session_File := To_Unbounded_String (Root & "/missing-session");
         Env.Clear ("BACKUP_PROTON_KEYRING_ACCOUNT");
         Env.Clear ("BACKUP_PROTON_SESSION_KEY_FILE");
         Env.Clear ("BACKUP_PROTON_MAILBOX_PASSWORD_FILE");
         Expect (Upload_Archive (URL, Source, Direct, Report, Diagnostic), Remote_Authentication_Failed);
         Expect (Read_Inventory (URL, Source, Direct, Inventory, Diagnostic), Remote_Authentication_Failed);
         Expect (Download_Archive (URL, Restore, Direct, Report, Diagnostic), Remote_Authentication_Failed);
         Expect (Delete_Remote_Object (URL, Source, "target.zip", Direct, Diagnostic), Remote_Authentication_Failed);
         Expect (Upload_Archive ("protondrive://shared/target.zip", Source, Direct, Report, Diagnostic),
                 Remote_Invalid_URL);
         Direct.Proton_Drive_Session_File := To_Unbounded_String ("descriptor");
         Expect (Upload_Archive (URL, Source, Direct, Report, Diagnostic), Remote_Invalid_URL);
         pragma Assert (not FS.Exists (Restore) and then not FS.Exists (Root & "/my-files/Nightly copies"));
         declare
            use type Backup.Jobs.Job_Status;
            Job : constant String := Root & "/retention.conf";
         begin
            --  Inventory for a native job must never reach the signed-in CLI,
            --  even when the native credentials cannot be loaded.
            Files.Write_Raw_File
              (Job, "format=backup-job-v1" & ASCII.LF & "name=retention" & ASCII.LF &
               "source=" & Source & ASCII.LF & "output=" & Root & "/retained.zip" & ASCII.LF &
               "dry_run=true" & ASCII.LF & "remote=protondrive://my-files/jobs/" & ASCII.LF &
               "remote_proton_drive_native_session_file=" & Root & "/missing-session" & ASCII.LF &
               "upload_after=true" & ASCII.LF & "retention_after=true" & ASCII.LF & "retention=count:0" & ASCII.LF);
            pragma Assert (Backup.Jobs.Execute (Job, Diagnostic => Diagnostic) = Backup.Jobs.Job_Retention_Failed,
                           To_String (Diagnostic));
            pragma Assert (not FS.Exists (Root & "/cli-info"));
         end;
      end;
      Files.Write_Raw_File (Root & "/throttle", "");
      Options.Retry_Count := 1;
      Expect (Upload_Archive (URL, Source, Options, Report, Diagnostic));
      pragma Assert (Report.Verified and then Report.Retried = 1);
      Expect (Read_Inventory (URL, Source, Options, Inventory, Diagnostic));
      pragma Assert (Inventory.First_Element.Archive_Id = "target.zip");
      Expect (Download_Archive (URL, Restore, Options, Report, Diagnostic));
      pragma Assert (Files.Read_Raw_File (Source) = Files.Read_Raw_File (Restore));
      Expect (Delete_Remote_Object (URL, Source, "target.zip", Options, Diagnostic));
      Expect (Read_Inventory (URL, Source, Options, Inventory, Diagnostic));
      pragma Assert (Inventory.Is_Empty and then FS.Exists (Root & "/trashed"));
      FS.Create_Directory (Root & "/my-files/Nightly copies/sub/unrelated.zip");
      Expect (Delete_Remote_Object (URL, Source, "unrelated.zip", Options, Diagnostic), Remote_Unsafe_Namespace);
      Expect (Download_Archive ("proton-drive://my-files/../escape.zip", Restore, Options, Report, Diagnostic),
              Remote_Unsafe_Namespace);
      declare
         File : IO.File_Type;
         Buffer : constant Ada.Streams.Stream_Element_Array (1 .. 65_536) := [others => 7];
      begin
         IO.Create (File, IO.Out_File, Source);
         for I in 1 .. 513 loop
            IO.Write (File, Buffer);
         end loop;
         IO.Close (File);
      end;
      Options.Upload_Behavior := Upload_Resume_If_Supported;
      Files.Write_Raw_File (Root & "/interrupt", "");
      Expect (Upload_Archive (URL, Source, Options, Report, Diagnostic), Remote_Copy_Failed);
      Expect (Download_Archive (URL, Restore, Options, Report, Diagnostic), Remote_Partial_Object);
      Files.Write_Raw_File (Root & "/resume", "");
      Expect (Upload_Archive (URL, Source, Options, Report, Diagnostic));
      pragma Assert (Report.Verified);
      Expect (Download_Archive (URL, Restore, Options, Report, Diagnostic));
      pragma Assert (Report.Verified and then FS.Size (Source) = FS.Size (Restore));
      declare
         Folder : constant String := Root & "/my-files/Nightly copies/sub/target.zip/";
         Hash : constant String := Files.Read_Raw_File (Folder & "backup-parts-v1") (1 .. 64);
      begin
         Files.Write_Raw_File (Folder & Hash & "-2", "corrupt");
         Files.Write_Raw_File (Restore, "keep");
         Status := Download_Archive (URL, Restore, Options, Report, Diagnostic);
         Expect (Status, Remote_Verify_Failed);
         pragma Assert (Files.Read_Raw_File (Restore) = "keep");
      end;
   end Exercise;
begin
   --  The checks compare the English messages of the programs they start.
   Ada.Environment_Variables.Set ("LC_ALL", "C");
   if Argument_Count > 0 then
      Fixture;
      return;
   end if;
   declare
      Root : constant String := Hostkit.Fs.Create_Temporary_Directory ("backup-proton-test-");
   begin
      if Root = "" then
         raise Program_Error;
      end if;
      Exercise (Root);
      Files.Delete_Tree (Root);
      Ada.Text_IO.Put_Line ("Proton Drive CLI tests passed");
   exception
      when others =>
         if Root /= "" then
            Files.Delete_Tree (Root);
         end if;
         raise;
   end;
end Backup_Proton_CLI_Tests;
