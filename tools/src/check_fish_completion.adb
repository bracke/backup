with Ada.Text_IO;
with Ada.Strings.Unbounded;
with Backup_Tool_Support;
with Project_Tools.Processes;

procedure Check_Fish_Completion is
   --  backup fish completion smoke
   package P renames Project_Tools.Processes;
   Binding : constant String := "share/completions/backup.fish";
   Result : constant P.Captured_Process := P.Capture
     ("completion", ".", "bin/backup_complete",
      [P.Argument ("--fish")]);
begin
   Backup_Tool_Support.Require_Contains (Binding, "backup_complete --fish", "missing completion binding");
   if Result.Status /= 0 or else Ada.Strings.Unbounded.Index
     (Result.Output, "compression|CHOICE|Compression mode|auto store deflate bzip2 lzma zstd") = 0
   then
      Backup_Tool_Support.Fail ("incorrect Fish completion data");
   end if;
   Ada.Text_IO.Put_Line ("backup completion check passed: " & Binding);
end Check_Fish_Completion;
