with Ada.Directories;
with Ada.Environment_Variables;
with Project_Tools.Test_Fixtures;
with Project_Tools.Processes;
with Ada.Strings.Unbounded;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Backup_Tool_Support;

procedure Check_Proton_Drive_Compatibility is
   --  Live-check knobs: BACKUP_PROTON_DRIVE_COMPAT_REMOTE BACKUP_PROTON_DRIVE_COMPAT_STRICT
   --  BACKUP_PROTON_DRIVE_COMPAT_ALLOW_FIXTURE BACKUP_PROTON_DRIVE_COMPAT_SESSION_FILE
   Backup_Bin : constant String := Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_BACKUP_BIN", "./bin/backup");
   Fixture    : constant String :=
     Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_FIXTURE", "./tests/bin/backup_http_remote_live_tests");
   Remote     : constant String := Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_REMOTE");
   Strict     : constant Boolean :=
     Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_STRICT") = "1"
     or else Backup_Tool_Support.Env ("CI") = "true";
   Allow      : constant Boolean := Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_ALLOW_FIXTURE") = "1";

   procedure Check_Arguments is
      package P renames Project_Tools.Processes;
      Canary : constant String := "private-test-value";
      Login : constant String := "--proton-drive-login ";
      Share : constant String := "Check share arguments";
      Link : constant String := Login & "--public-link-native session share ";
      Tree : constant String := "--sync-tree --native session --remote protondrive://my-files/folder local state ";

      Live : constant String := "./tests/bin/backup_proton_live_tests";
      procedure Reject (Command, Expected : String; Program : String := Backup_Bin) is
         Result : constant P.Captured_Process :=
           P.Capture_Command (Ada.Directories.Full_Name (Program), P.Split_Arguments (Command),
                              Input => Canary & ASCII.LF, Err_To_Out => True);
         use Ada.Strings.Unbounded;
      begin
         if Result.Status /= 1 or else Index (Result.Output, Expected) = 0
           or else Index (Result.Output, Canary) > 0
         then
            Backup_Tool_Support.Fail ("Proton CLI did not reject invalid arguments safely for " & Expected);
         end if;
      end Reject;
   begin
      Reject (Login & "--create-share-native session ../" & Canary, Share);
      Reject (Login & "--lookup-key-native session a@example.invalid --fingerprint", "Invalid native Proton");
      Reject (Login & "--restore-parts-native session path output extra", "Invalid native Proton");
      Reject (Login & "--unknown-native session path " & Canary, "Invalid native Proton");
      --  A correctly parsed signer reaches credential loading. Force it to
      --  fail before account access even on a configured workstation.
      declare
         package Env renames Ada.Environment_Variables;
         Name : constant String := "BACKUP_PROTON_SESSION_KEY_FILE";
         Present : constant Boolean := Env.Exists (Name);
         Original : constant String := Env.Value (Name, "");
      begin
         Env.Set (Name, ".");
         Reject (Login & "--list-share-native session share --signer user@example.org --fingerprint "
                 & "1234567890123456789012345678901234567890 --contributor writer@example.org AGENTS.md",
                 "Cannot read Proton credentials");
         if Present then
            Env.Set (Name, Original);
         else
            Env.Clear (Name);
         end if;
      end;
      Reject (Login & "--invite-external-native session share admin " & Canary & "@example.org", Share);
      Reject (Link & "owner never", Share);
      Reject (Link & "viewer 1", Share);
      Reject (Link & "editor -1", Share);
      Reject (Link & "viewer never --clear-password", Share);
      Reject (Link & "viewer never --update ../" & Canary, Share);
      Reject (Link & "editor never --password " & Canary, Share);
      Reject (Tree & "--skip-special --skip-special", "Use --sync-tree");
      Reject (Tree & "--watch 0 --skip-special", "Use --sync-tree");
      Reject ("--require-security-key", "backup_proton_live_tests --live", Live);
      Reject ("--live --require-captcha --require-captcha", "backup_proton_live_tests --live", Live);
      Reject ("--live --compare ../escape " & Canary, "backup_proton_live_tests --live", Live);
      Reject ("--live --require-security-key --require-captcha", "Interactive terminal required", Live);
      Ada.Text_IO.Put_Line ("Proton native CLI rejection tests passed");
   end Check_Arguments;
begin
   if Remote = "" then
      if Strict and then not Allow then
         Backup_Tool_Support.Fail ("real Proton Drive compatibility settings are required in CI/strict mode");
      end if;
      Check_Arguments;
      Backup_Tool_Support.Run ("proton-drive fixture", Fixture, [1 .. 0 => <>]);
      Backup_Tool_Support.Run
        ("proton-drive multipart recovery", "./tests/bin/backup_proton_recovery_tests", [1 .. 0 => <>]);
      Backup_Tool_Support.Run
        ("proton-drive native authentication", "./tests/bin/backup_proton_native_tests", [1 .. 0 => <>]);
      Backup_Tool_Support.Run
        ("proton-drive CLI fixture", "./tests/bin/backup_proton_cli_tests", [1 .. 0 => <>]);
      Ada.Text_IO.Put_Line ("backup Proton Drive compatibility fixture passed");
      return;
   end if;
   declare
      Tmp : constant String := Project_Tools.Test_Fixtures.Fresh_Temp_Dir ("backup-proton-drive");
      Config : constant String := Tmp & "/remote.conf";
      Archive : constant String := Tmp & "/remote-compat.zip";
      Restore : constant String := Tmp & "/restore/remote-compat.zip";
      Input : constant String := Tmp & "/input.txt";
      Session_File : constant String := Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_SESSION_FILE");
      Native : constant String := Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_NATIVE_SESSION_FILE");
      Text : constant String :=
        "remote=" & Remote & ASCII.LF &
        (if Native /= "" then "proton_drive_native_session_file=" & Native & ASCII.LF else "") &
        (if Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_API_BASE") /= "" then "proton_drive_api_base="
           & Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_API_BASE")
           & ASCII.LF else "")
           &
        (if Session_File /= "" then "proton_drive_session_file=" & Session_File & ASCII.LF else "") &
        (if Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_USER_ADDRESS") /= "" then "proton_drive_user_address="
           & Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_USER_ADDRESS")
           & ASCII.LF else "")
           &
        (if Session_File = "" then ""
         else "proton_drive_app_version=" &
           Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_APP_VERSION", "external-drive-backup@0.1.0-alpha") &
           ASCII.LF) &
        "retry_count=1" & ASCII.LF;
   begin
      if Native /= "" and then
        (Session_File /= "" or else
           (Backup_Tool_Support.Env ("BACKUP_PROTON_KEYRING_ACCOUNT") = ""
            and then (Backup_Tool_Support.Env ("BACKUP_PROTON_SESSION_KEY_FILE") = ""
                      or else Backup_Tool_Support.Env ("BACKUP_PROTON_MAILBOX_PASSWORD_FILE") = ""))
         or else Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_API_BASE") /= ""
         or else Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_USER_ADDRESS") /= ""
         or else Backup_Tool_Support.Env ("BACKUP_PROTON_DRIVE_COMPAT_APP_VERSION") /= "")
      then
         Backup_Tool_Support.Fail ("Use a keyring or both credential files without descriptor settings");
      end if;
      if Session_File = ""
        and then Ada.Strings.Fixed.Index (Remote, "protondrive://my-files/") /= 1
        and then Ada.Strings.Fixed.Index (Remote, "proton-drive://my-files/") /= 1
      then
         Backup_Tool_Support.Fail ("Proton Drive compatibility credentials are required: set BACKUP_PROTON_DRIVE_CO"
                                   & "MPAT_SESSION_FILE");
      end if;
      Backup_Tool_Support.Ensure_Parent (Restore);
      Backup_Tool_Support.Write_Text (Config, Text);
      Backup_Tool_Support.Write_Text (Input, "backup Proton Drive compatibility payload" & ASCII.LF);
      Backup_Tool_Support.Run
        ("proton-drive upload",
         Backup_Bin,
         [1 => new String'("--remote-config"),
         2 => new String'(Config),
         3 => new String'("--upload"),
         4 => new String'(Archive),
         5 => new String'(Input)]);
      Backup_Tool_Support.Run
        ("proton-drive restore",
         Backup_Bin,
         [1 => new String'("--remote-config"),
         2 => new String'(Config),
         3 => new String'("--restore-remote"),
         4 => new String'(Restore)]);
      Backup_Tool_Support.Require_File (Restore, "Proton Drive compatibility restore did not produce an archive");
      if not Backup_Tool_Support.Same_File (Archive, Restore) then
         Backup_Tool_Support.Fail ("Proton Drive restored archive differs from upload");
      end if;
      Backup_Tool_Support.Run
        ("proton-drive verify", Backup_Bin, [new String'("--verify"), new String'(Restore)]);
      Backup_Tool_Support.Remove_Tree (Tmp);
      Ada.Text_IO.Put_Line ("backup Proton Drive compatibility gate passed");
   exception
      when others =>
         Backup_Tool_Support.Remove_Tree (Tmp);
         raise;
   end;
exception
   when Program_Error => null;
end Check_Proton_Drive_Compatibility;
