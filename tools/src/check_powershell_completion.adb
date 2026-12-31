with Ada.Text_IO;
with Ada.Strings.Unbounded;
with Backup_Tool_Support;
with Project_Tools.Processes;

procedure Check_Powershell_Completion is
   --  backup powershell completion smoke
   package P renames Project_Tools.Processes;
   Binding : constant String := "share/completions/backup.ps1";
   Result : constant P.Captured_Process := P.Capture
     ("completion", ".", "bin/backup_complete",
      [P.Argument ("--powershell"), P.Argument ("@--compression=z"), P.Argument ("@backup")]);
begin
   Backup_Tool_Support.Require_Contains (Binding, "backup_complete --powershell", "missing completion binding");
   if Result.Status /= 0 or else Ada.Strings.Unbounded.Index (Result.Output, "--compression=zstd") = 0 then
      Backup_Tool_Support.Fail ("incorrect Powershell completion data");
   end if;
   Ada.Text_IO.Put_Line ("backup completion check passed: " & Binding);
end Check_Powershell_Completion;
