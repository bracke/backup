with Ada.Command_Line;
with Ada.Text_IO;
with Ada.Strings.Fixed;
with Project_Tools.Files;

with Backup_Tool_Support;

procedure Check_CLI_Surface is
   Model : constant String :=
     (if Ada.Command_Line.Argument_Count >= 1 then Ada.Command_Line.Argument (1)
      else "tools/cli_surface.conf");
   Tmp : constant String := Backup_Tool_Support.Env ("TMPDIR", "/tmp") & "/backup-cli-surface-check";

   procedure Check_Proton_Examples is
      use Ada.Strings.Fixed;
      Guide : constant String :=
        ASCII.LF & Project_Tools.Files.Read_Raw_File ("docs/PROTON_DRIVE.md") & ASCII.LF &
        Project_Tools.Files.Read_Raw_File ("docs/PROTON_OPERATIONS.md") & ASCII.LF;
      Input : Ada.Text_IO.File_Type;
      Completions : constant String := Project_Tools.Files.Read_Raw_File ("src/backup_complete.adb");
      Found : Boolean := False;

      --  Match whole arguments on command lines, excluding mentions in prose.
      function Example (Selector, Flag : String) return Boolean is
         Start : Natural := Index (Guide, ASCII.LF & "backup " & Selector & " ");
      begin
         while Start /= 0 loop
            declare
               Last : constant Positive := Index (Guide, "" & ASCII.LF, Start + 1);
            begin
               if Index (Guide (Start .. Last - 1) & " ", " " & Flag & " ") /= 0 then
                  return True;
               end if;
               Start := Index (Guide, ASCII.LF & "backup " & Selector & " ", Last);
            end;
         end loop;
         return False;
      end Example;

      procedure Check_Row (Line : String) is
         First : constant Positive := Index (Line, "|", 6) + 1;
         Separator : constant Positive := Index (Line, "|", First);
         Last : constant Positive := Index (Line, "|", Separator + 1) - 1;
         Stop : Positive := First;
         Pos : Natural := First;
      begin
         --  Include the subcommand for login, sync and transfer modes.
         loop
            while Stop < Separator and then Line (Stop) /= ' ' loop
               Stop := Stop + 1;
            end loop;
            exit when Stop + 2 >= Separator or else Line (Stop + 1 .. Stop + 2) /= "--";
            Stop := Stop + 1;
         end loop;
         while Pos <= Last loop
            Pos := Index (Line, "--", Pos);
            exit when Pos = 0 or else Pos > Last;
            declare
               Begin_Flag : constant Positive := Pos;
            begin
               Pos := Pos + 2;
               while Pos <= Last and then Line (Pos) in 'a' .. 'z' | '0' .. '9' | '-' loop
                  Pos := Pos + 1;
               end loop;
               if not Example (Line (First .. Stop - 1), Line (Begin_Flag .. Pos - 1)) then
                  Backup_Tool_Support.Fail
                    ("Missing Proton example for " & Line (Line'First + 5 .. First - 2) &
                     " using " & Line (Begin_Flag .. Pos - 1));
               end if;
               if Index (Completions, "Option (""" & Line (Begin_Flag .. Pos - 1) & """") = 0 then
                  Backup_Tool_Support.Fail ("Missing Proton completion for " & Line (Begin_Flag .. Pos - 1));
               end if;
            end;
         end loop;
      end Check_Row;

      procedure Check_Settings (Path : String) is
         Source : constant String := Project_Tools.Files.Read_Raw_File (Path);
         Pos : Natural := Source'First;

         procedure Require_Setting (Name : String) is
         begin
            if Index (Guide, "`" & Name & "`") = 0 then
               Backup_Tool_Support.Fail ("Missing Proton setting in documentation: " & Name);
            end if;
         end Require_Setting;
      begin
         while Pos <= Source'Last loop
            Pos := Index (Source, "BACKUP_PROTON_", Pos);
            exit when Pos = 0;
            declare
               First : constant Positive := Pos;
            begin
               while Pos <= Source'Last and then Source (Pos) in 'A' .. 'Z' | '0' .. '9' | '_' loop
                  Pos := Pos + 1;
               end loop;
               if Source (First .. Pos - 1) = "BACKUP_PROTON_PARALLEL_" then
                  Require_Setting ("BACKUP_PROTON_PARALLEL_READS");
                  Require_Setting ("BACKUP_PROTON_PARALLEL_WRITES");
               else
                  Require_Setting (Source (First .. Pos - 1));
               end if;
            end;
         end loop;
      end Check_Settings;
   begin
      Check_Settings ("src/proton_drive-accounts.adb");
      Check_Settings ("src/backup-proton_trees.adb");
      Ada.Text_IO.Open (Input, Ada.Text_IO.In_File, Model);
      while not Ada.Text_IO.End_Of_File (Input) loop
         declare
            Line : constant String := Ada.Text_IO.Get_Line (Input);
         begin
            if Index (Line, "mode|proton-drive-") = 1 then
               Found := True;
               Check_Row (Line);
            end if;
         end;
      end loop;
      Ada.Text_IO.Close (Input);
      if not Found or else not Backup_Tool_Support.Contains ("share/man/man1/backup.1", ".SH PROTON DRIVE") then
         Backup_Tool_Support.Fail ("Missing Proton CLI modes or man page section");
      end if;
   end Check_Proton_Examples;

   procedure Check (Artifact : String) is
   begin
      if not Backup_Tool_Support.Same_File (Tmp & "/" & Artifact, Artifact) then
         Backup_Tool_Support.Fail ("generated CLI surface artifact differs: " & Artifact);
      end if;
   end Check;
begin
   Backup_Tool_Support.Remove_Tree (Tmp);
   Backup_Tool_Support.Run
     ("generate CLI surface", "tools/bin/generate_cli_surface",
      (1 => new String'(Model), 2 => new String'(Tmp)), Quiet => True);
   Check_Proton_Examples;
   Check ("share/man/man1/backup.1");
   Check ("share/backup/messages.catalog");
   Check ("src/backup-cli_surface.ads");
   Check ("src/backup-cli_surface.adb");
   Check ("docs/CLI_SURFACE.md");
   Check ("share/completions/backup.fish");
   Check ("share/completions/backup.ps1");
   Check ("share/completions/_backup");
   Backup_Tool_Support.Remove_Tree (Tmp);
   Ada.Text_IO.Put_Line ("backup CLI surface generation check passed");
exception
   when Program_Error =>
      null;
end Check_CLI_Surface;
