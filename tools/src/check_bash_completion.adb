with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Backup_Tool_Support;
with Project_Tools.Processes;

procedure Check_Bash_Completion is
   package P renames Project_Tools.Processes;
   Program : constant String :=
     (if Ada.Command_Line.Argument_Count = 0 then "bin/backup_complete" else Ada.Command_Line.Argument (1));

   procedure Check (Word, Previous, Expected : String) is
      Result : constant P.Captured_Process := P.Capture
        ("completion", ".", Program, [P.Argument ("backup"), P.Argument (Word), P.Argument (Previous)]);
      Output : constant String := Ada.Strings.Unbounded.To_String (Result.Output);
   begin
      if Result.Status /= 0 or else
        (Output /= Expected and then Output /= Expected & ASCII.LF and then Output /= Expected & ASCII.CR & ASCII.LF)
      then
         Backup_Tool_Support.Fail ("unexpected completion for " & Previous & " " & Word & " -> " & Output);
      end if;
   end Check;

   --  As bash calls it: it splits Line at '=' and blanks.
   procedure Check_Line (Line, Word, Previous, Expected : String) is
      Length : constant String := Line'Length'Image;
   begin
      Ada.Environment_Variables.Set ("COMP_LINE", Line);
      Ada.Environment_Variables.Set ("COMP_POINT", Length (Length'First + 1 .. Length'Last));
      Check (Word, Previous, Expected);
      Ada.Environment_Variables.Clear ("COMP_LINE");
      Ada.Environment_Variables.Clear ("COMP_POINT");
   end Check_Line;
begin
   Backup_Tool_Support.Require_File (Program);
   Check ("--comp", "backup", "--compression");
   Check ("--compression=z", "backup", "--compression=zstd");
   Check ("st", "--symlinks", "store-link");
   Check ("a", "--cipher", "aes256-gcm");
   Check ("t", "--retention-policy", "tiered:");
   Check ("--comp", "--output-dir", "");
   Check ("--invalid", "backup", "");
   Check ("--sync-t", "backup", "--sync-tree");
   Check ("--nat", "--verify", "--native");
   Check ("--nat", "--proton-drive-login", "--native");
   Check ("--restore-shared-", "--proton-drive-login", "--restore-shared-file-native");
   Check ("preview-m", "--sync-service", "preview-macos");
   Check_Line ("backup --compression=z", "z", "=", "zstd");
   Check_Line ("backup --symlinks=st", "st", "=", "store-link");
   Check_Line ("backup --cipher=", "", "=", "aes256-gcm");
   Check_Line ("backup --cipher=", "=", "--cipher", "aes256-gcm");
   Check_Line ("backup --comp", "--comp", "backup", "--compression");
   Check_Line ("backup --symlinks st", "st", "--symlinks", "store-link");
   Ada.Text_IO.Put_Line ("backup completion check passed");
end Check_Bash_Completion;
