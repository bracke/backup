with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Backup.Desktop_Commands;
with Backup.Desktop_Settings;
with Backup.Desktop_View;
with Guikit.Row_Form;
with Hostkit.Fs;
with Hostkit.Metadata;
with Hostkit.Private_Paths;
with Project_Tools.Files;

--  Everything but the drawing: run with the path of the backup program.
procedure Backup_Desktop_Tests is
   package Files renames Project_Tools.Files;
   package Form renames Guikit.Row_Form;
   package Settings renames Backup.Desktop_Settings;
   package View renames Backup.Desktop_View;
   use Ada.Strings.Unbounded;
   use type Form.Cell_Kind;
   use type Settings.Settings;
   use type Settings.Option_Set;

   type Words is array (Positive range <>) of Unbounded_String;

   function "+" (Item : String) return Unbounded_String renames To_Unbounded_String;

   Failures : Natural := 0;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Failures := Failures + 1;
         Ada.Text_IO.Put_Line ("FAIL: " & Message);
      end if;
   end Check;

   Root   : constant String :=
     Ada.Directories.Full_Name (Hostkit.Fs.Create_Temporary_Directory ("backup-desktop-tests"));
   State  : constant String := Root & "/state";
   Program : constant String := Ada.Directories.Full_Name (Ada.Command_Line.Argument (1));
   Good   : Settings.Settings;

   function Text (Item : Settings.Settings) return String is
      Result : Unbounded_String;
   begin
      for Word of Settings.Arguments (Item, State) loop
         Append (Result, Word & "|");
      end loop;
      return To_String (Result);
   end Text;

   function Load_Fails return Boolean is
      Item : Settings.Settings;
      pragma Unreferenced (Item);
   begin
      Item := Settings.Load (State);
      return False;
   exception
      when Settings.Invalid =>
         return True;
   end Load_Fails;

   procedure Test_Settings is
      Item : Settings.Settings;
      Path : constant String := State & "/" & Settings.File_Name;
   begin
      Check (Settings.Load (State) = Item, "no saved settings give the defaults");
      Check (Settings.Problem (Item, State) /= "", "empty settings are refused");
      Check (Settings.Problem (Good, State) = "", "good settings are accepted: " & Settings.Problem (Good, State));
      Check (Text (Good) = "--sync-tree|--native|" & Root & "/session|--remote|protondrive://my-files/Documents/A b|"
             & Root & "/local|" & State & "|", "plain arguments: " & Text (Good));

      for Bad of Words'[+"", +"/a", +"a/", +"a//b", +"../a", +"a/./b", +"a\b", +"protondrive:x",
                                +("a" & ASCII.LF)]
      loop
         Item := Good;
         Item.Texts (Settings.Remote) := Bad;
         Check (Settings.Problem (Item, State) /= "", "remote folder is refused: " & To_String (Bad));
      end loop;
      Item := Good;
      Item.Texts (Settings.Session) := To_Unbounded_String ("session");
      Check (Settings.Problem (Item, State) /= "", "a relative path is refused");
      Item.Texts (Settings.Session) := To_Unbounded_String (Root & "/local");
      Check (Settings.Problem (Item, State) /= "", "a folder is no session");
      Item := Good;
      Item.Options (Settings.Propagate_Deletes) := True;
      Check (Settings.Problem (Item, State) /= "", "deletions need two-way sync");
      Item := Good;
      Item.Policy := Settings.Keep_Both;
      Check (Settings.Problem (Item, State) /= "", "keeping both needs two-way sync");

      Item.Options := [others => True];
      Item.Texts (Settings.Ignore) := To_Unbounded_String (Root & "/ignore");
      Check (Text (Item) = Text (Good) & "--two-way|--queue-offline|--detect-renames|--propagate-deletes|"
             & "--remote-resume|--notify|--sync-ignore|" & Root & "/ignore|--keep-both|",
             "all arguments: " & Text (Item));
      Check (Settings.Service_Answers (Item, State)
             = Root & "/session" & ASCII.LF & Root & "/local" & ASCII.LF & State & ASCII.LF & "Documents/A b"
             & ASCII.LF & "y" & ASCII.LF & "y" & ASCII.LF & "y" & ASCII.LF & "y" & ASCII.LF & "y" & ASCII.LF
             & "y" & ASCII.LF & Root & "/ignore" & ASCII.LF & "keep-both" & ASCII.LF,
             "service answers");

      Files.Write_Raw_File (Path & ".new", "left by a crash");
      Settings.Save (Item, State);
      Check (Settings.Load (State) = Item, "settings are loaded as they were saved");
      Check (not Hostkit.Metadata.Mode_Bits_Are_Native or else Hostkit.Metadata.Private_To_Current_User (Path),
             "the settings file is private");
      --  The file of the former Python program.
      Files.Write_Raw_File
        (Path, "{""session"": ""/s"", ""local"": ""/l"", ""remote"": ""R"", ""ignore"": """", "
         & """flags"": [""--two-way"", ""--notify""], ""policy"": ""--prefer-remote""}");
      Item := Settings.Load (State);
      Check (Item.Options = Settings.Option_Set'[Settings.Two_Way | Settings.Notify => True, others => False]
             and then Settings."=" (Item.Policy, Settings.Prefer_Remote)
             and then Item.Texts (Settings.Session) = "/s",
             "an earlier settings file is read");
      for Bad of Words'[+"", +"[]", +"{}", +"{""session"": 1}",
                                +("{""session"": """", ""local"": """", ""remote"": """", ""ignore"": """", "
                                  & """flags"": [""--no-such""], ""policy"": ""report""}")]
      loop
         Files.Write_Raw_File (Path, To_String (Bad));
         Check (Load_Fails, "damaged settings are refused: " & To_String (Bad));
      end loop;
      Ada.Directories.Delete_File (Path);
      if Hostkit.Metadata.Mode_Bits_Are_Native then
         Check (Hostkit.Metadata.Set_Permissions (State, 8#755#) and then Load_Fails,
                "a state folder open to others is refused");
         Check (Hostkit.Metadata.Set_Permissions (State, 8#700#), "the state folder is private again");
      end if;
   end Test_Settings;

   function Full (Path : String) return String renames Ada.Directories.Full_Name;

   function Find (Key : String) return Form.Cell is
   begin
      for Row of View.Rows (80) loop
         for Cell of Row.Cells loop
            if Cell.Key = Key then
               return Cell;
            end if;
         end loop;
      end loop;
      return (others => <>);
   end Find;

   function Shows (Part : String) return Boolean is
     (for some Row of View.Rows (200) =>
        (for some Cell of Row.Cells => Index (Cell.Value, Part) > 0));

   procedure Press (Key : String) is
   begin
      Check (Find (Key).Kind = Form.Button and then Find (Key).Enabled, "button can be pressed: " & Key);
      View.Apply ((Kind => Form.Pressed, Key => To_Unbounded_String (Key), others => <>));
   end Press;

   procedure Enter (Item : Settings.Field; Value : String) is
   begin
      View.Apply
        ((Kind => Form.Text_Changed, Key => To_Unbounded_String (View.Field_Prefix & Item'Image),
          Text => To_Unbounded_String (Value), others => <>));
   end Enter;

   --  Wait until both lanes are free.
   procedure Settle is
      Ignored : Boolean;
   begin
      for Attempt in 1 .. 600 loop
         Ignored := View.Update;
         exit when not Backup.Desktop_Commands.Busy (Backup.Desktop_Commands.Status_Lane)
           and then not Backup.Desktop_Commands.Busy (Backup.Desktop_Commands.Work_Lane);
         delay 0.05;
      end loop;
   end Settle;

   function Option_Key (Item : Settings.Option) return String is (View.Option_Prefix & Item'Image);

   procedure Test_View (Echo : String) is
   begin
      View.Open (Program, State);
      Settle;
      Check (Shows ("No recorded sync result"), "a new state folder has no result");

      --  Pause and resume through the real program.
      Press (View.Pause_Key);
      Settle;
      Check (Settings.Paused (State) and then Shows ("Sync paused")
             and then not Find (View.Pause_Key).Enabled, "pause");
      Press (View.Resume_Key);
      Settle;
      Check (not Settings.Paused (State) and then not Find (View.Resume_Key).Enabled, "resume");

      Press (View.Save_Key);
      Check (Shows ("existing encrypted session"), "empty settings are not saved");
      for Item in Settings.Field loop
         Enter (Item, To_String (Good.Texts (Item)));
      end loop;
      Press (View.Save_Key);
      Check (Settings.Load (State) = Good, "the window saves what was entered");

      --  Deletion propagation follows two-way sync.
      Check (not Find (Option_Key (Settings.Propagate_Deletes)).Enabled, "deletions are off without two-way sync");
      Press (Option_Key (Settings.Two_Way));
      Press (Option_Key (Settings.Propagate_Deletes));
      Press (Option_Key (Settings.Two_Way));
      Check (Index (Find (Option_Key (Settings.Propagate_Deletes)).Value, "[x]") = 0,
             "deletions are switched off with two-way sync");

      --  The real program refuses the empty session.
      Press (View.Preview_Key);
      Check (View.Working and then not Find (View.Save_Key).Enabled, "a run locks the settings");
      Settle;
      Check (Shows ("Failed") and then not Find (View.Sync_Key).Enabled,
             "a failed preview does not allow a sync");

      --  Choose a file and a folder from the lists.
      Press (View.Browse_Prefix & Settings.Field'Image (Settings.Ignore));
      Check (View.Go_Back and then not View.Go_Back, "the file list can be left");
      Press (View.Browse_Prefix & Settings.Field'Image (Settings.Session));
      Check (Shows ("local/") and then Shows ("session"), "the file list shows folders and files");
      Press (View.Entry_Prefix & "1");
      Check (Shows (Full (Root & "/local")), "a folder in the list opens");
      Press (View.Entry_Prefix & "0");
      Press (View.Entry_Prefix & "4");
      Check (Find (View.Field_Prefix & "SESSION").Value = Full (Root & "/session"), "a file can be chosen");
      Press (View.Browse_Prefix & Settings.Field'Image (Settings.Local));
      Check (not Shows ("ignore"), "a folder is chosen from folders");
      Press (View.Choose_Folder_Key);
      Check (Find (View.Field_Prefix & "LOCAL").Value = Full (Root & "/local"), "a folder can be chosen");

      --  A program that succeeds and prints its arguments stands in for backup.
      if Echo /= "" then
         View.Open (Echo, State);
         Settle;
         Press (View.Preview_Key);
         Settle;
         Check (Shows ("Completed") and then Shows ("--dry-run") and then Find (View.Sync_Key).Enabled,
                "a preview allows a sync");
         Press (Option_Key (Settings.Notify));
         Check (not Find (View.Sync_Key).Enabled, "a changed option needs a new preview");
         Press (View.Preview_Key);
         Settle;
         Press (View.Sync_Key);
         Check (not View.Working and then Shows ("Apply sync changes now?"), "a sync is confirmed first");
         Press (View.Confirm_Key);
         Settle;
         Check (Shows ("--notify") and then not Shows ("--dry-run") and then not Find (View.Sync_Key).Enabled,
                "the reviewed sync runs once");

         Press (View.Service_Install_Key);
         Settle;
         Check (Shows ("Review the current") and then not Shows ("setup"), "an unseen service is not installed");
         Press (View.Service_Install_Key);
         Settle;
         Check (Shows ("Install and enable"), "a seen service can be installed");
         Press (View.Cancel_Key);
         Press (View.Service_Install_Key);
         Settle;
         Press (View.Confirm_Key);
         Settle;
         Check (Shows ("--sync-service setup --advanced"), "a confirmed service is set up");
      end if;
   end Test_View;

begin
   --  The checks compare the English messages of the programs they start.
   Ada.Environment_Variables.Set ("LC_ALL", "C");
   Check (Hostkit.Private_Paths.Ensure_Directory (State), "the state folder is private");
   Ada.Directories.Create_Directory (Root & "/local");
   Files.Write_Raw_File (Root & "/session", "");
   Files.Write_Raw_File (Root & "/ignore", "");
   Good.Texts :=
     [Settings.Session => To_Unbounded_String (Root & "/session"),
      Settings.Local   => To_Unbounded_String (Root & "/local"),
      Settings.Remote  => To_Unbounded_String ("Documents/A b"),
      Settings.Ignore  => Null_Unbounded_String];
   Test_Settings;
   Test_View (if Ada.Directories.Exists ("/bin/echo") then "/bin/echo" else "");
   Ada.Directories.Delete_Tree (Root);
   if Failures = 0 then
      Ada.Text_IO.Put_Line ("desktop tests passed");
   else
      Ada.Text_IO.Put_Line (Failures'Image & " desktop test failure(s)");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Backup_Desktop_Tests;
