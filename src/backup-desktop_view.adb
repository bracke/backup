with Ada.Exceptions;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Backup.Desktop_Commands;
with Guikit.Utf8;
with Hostkit.Fs;
with Hostkit.Host;

package body Backup.Desktop_View is
   package Commands renames Backup.Desktop_Commands;
   package Form renames Guikit.Row_Form;
   package FS renames Ada.Directories;
   package Name_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);
   use Ada.Strings.Unbounded;
   use type Settings.Field;
   use type Settings.Option;
   use type Form.Change_Kind;
   use type Form.Cell_Kind;
   use type FS.File_Kind;
   use type Hostkit.Host.Kind;
   use type Hostkit.String_Vectors.Vector;

   type Screen is (Main, Question, Browser);
   type Job is (Nothing, Preview, Sync, Service_Preview, Service_Check, Service_Setup);

   Status_Timeout  : constant := 15_000;
   Service_Timeout : constant := 30_000;
   Most_Lines      : constant := 2_000;
   Most_Entries    : constant := 2_000;
   Last_Result     : constant String := "No recorded sync result";

   Backup_Program : UString;
   State_Folder   : UString;
   Chosen         : Settings.Settings;
   Shown          : Screen := Main;
   Log            : UString;
   Status         : UString := To_Unbounded_String (Last_Result);
   Status_Error   : UString;
   --  A pause or resume is followed by reading the status.
   Changing_Pause : Boolean := False;

   Current : Job := Nothing;
   --  The command of the running job and, after a preview that succeeded, the
   --  one that may be applied.
   Started  : Words;
   Reviewed : Words;
   --  The service configuration that was shown last.
   Answers         : UString;
   Review_Answers  : UString;
   Review_Preview  : UString;

   --  The open question, and what a yes starts.
   Question_Text : UString;
   Question_Yes  : UString;
   After_Yes     : Job := Nothing;

   Browsing      : Settings.Field := Settings.Session;
   Browse_Folder : UString;
   Folders       : Name_Sets.Set;
   Files         : Name_Sets.Set;
   Browse_Error  : UString;

   function Field_Title (Item : Settings.Field) return String is
     (case Item is
         when Settings.Session => "Encrypted session",
         when Settings.Local   => "Local folder",
         when Settings.Remote  => "My Files folder",
         when Settings.Ignore  => "Ignore file (optional)");

   function Option_Title (Item : Settings.Option) return String is
     (case Item is
         when Settings.Two_Way           => "Two-way sync",
         when Settings.Queue_Offline     => "Queue offline",
         when Settings.Detect_Renames    => "Detect renames",
         when Settings.Propagate_Deletes => "Propagate deletions",
         when Settings.Resume            => "Resume transfers",
         when Settings.Notify            => "Notify");

   function Policy_Title (Item : Settings.Conflict_Policy) return String is
     (case Item is
         when Settings.Report        => "Stop and report",
         when Settings.Keep_Both     => "Keep both",
         when Settings.Prefer_Local  => "Prefer local",
         when Settings.Prefer_Remote => "Prefer remote");

   procedure Say (Text : String) is
   begin
      Log := To_Unbounded_String (Text);
   end Say;

   --  A preview holds only for the choices it was made with.
   procedure Forget_Reviews is
   begin
      Reviewed.Clear;
      Review_Answers := Null_Unbounded_String;
      Review_Preview := Null_Unbounded_String;
   end Forget_Reviews;

   function Working return Boolean is (Current /= Nothing);

   procedure Explain_Waiting is
   begin
      Say ("The window closes only after the running command has finished.");
   end Explain_Waiting;

   --  Text that can be drawn: valid UTF-8 without control characters.
   function Drawable (Text : String) return String is
      Valid  : constant Boolean := Guikit.Utf8.Is_Valid (Text);
      Result : String := Text;
   begin
      for Ch of Result loop
         if Ch < ' ' or else Ch = ASCII.DEL then
            Ch := ' ';
         elsif not Valid and then Ch > ASCII.DEL then
            Ch := '?';
         end if;
      end loop;
      return Result;
   end Drawable;

   ----------
   -- Rows --
   ----------

   function Text_Cell
     (Text : String; Look : Form.Tone := Form.Plain; Columns : Natural := 0) return Form.Cell is
     (Form.Cell'(Kind    => Form.Caption,
                 Value   => To_Unbounded_String (Text),
                 Look    => Look,
                 Columns => Columns,
                 others  => <>));

   function Button
     (Key, Label : String; Enabled : Boolean := True; Name : String := "") return Form.Cell is
     (Form.Cell'(Key     => To_Unbounded_String (Key),
                 Name    => To_Unbounded_String (Name),
                 Kind    => Form.Button,
                 Value   => To_Unbounded_String (Label),
                 Enabled => Enabled,
                 others  => <>));

   procedure Add_Row
     (To         : in out Form.Row_Vectors.Vector;
      Cells      : Form.Cell_Vectors.Vector;
      Line_Above : Boolean := False;
      At_End     : Boolean := False) is
   begin
      To.Append (Form.Row'(Cells, Line_Above, At_End));
   end Add_Row;

   --  Text in lines of at most Columns characters, broken at blanks.
   procedure Add_Text
     (To         : in out Form.Row_Vectors.Vector;
      Text       : String;
      Columns    : Positive;
      Look       : Form.Tone := Form.Plain;
      Line_Above : Boolean := False)
   is
      First : Positive := Text'First;
      Count : Natural := 0;
      Line  : Boolean := Line_Above;

      procedure Add_Line (Source : String) is
         Rest : Unbounded_String := To_Unbounded_String (Drawable (Source));
      begin
         loop
            declare
               Whole : constant String := To_String (Rest);
               Part  : constant String := Guikit.Utf8.Prefix_By_Units (Whole, Columns);
               Cut   : Natural := Part'Length;
               Blank : Natural;
            begin
               if Cut < Whole'Length then
                  Blank := Ada.Strings.Fixed.Index (Part, " ", Ada.Strings.Backward);
                  if Blank > Part'First + Columns / 2 then
                     Cut := Blank - Part'First + 1;
                  elsif Cut = 0 then
                     Cut := Whole'Length;
                  end if;
               end if;
               Add_Row (To, [Text_Cell (Whole (Whole'First .. Whole'First + Cut - 1), Look)], Line_Above => Line);
               Line := False;
               Count := Count + 1;
               exit when Cut = Whole'Length or else Count >= Most_Lines;
               Rest := To_Unbounded_String (Whole (Whole'First + Cut .. Whole'Last));
            end;
         end loop;
      end Add_Line;
   begin
      for Index in Text'Range loop
         if Text (Index) = ASCII.LF then
            Add_Line (Text (First .. Index - 1));
            First := Index + 1;
            if Count >= Most_Lines then
               Add_Row (To, [Text_Cell ("The rest is left out. Use backup in a terminal to see all.", Form.Muted)]);
               return;
            end if;
         end if;
      end loop;
      if First <= Text'Last then
         Add_Line (Text (First .. Text'Last));
      end if;
   end Add_Text;

   function Main_Rows (Columns : Positive) return Form.Row_Vectors.Vector is
      Result : Form.Row_Vectors.Vector;
      Free   : constant Boolean := not Working;
      Paused : constant Boolean := Settings.Paused (To_String (State_Folder));
      Ready  : constant Boolean := not Commands.Busy (Commands.Status_Lane);
      Cells  : Form.Cell_Vectors.Vector;

      function Option_Cell (Item : Settings.Option) return Form.Cell is
        (Button
           (Key     => Option_Prefix & Item'Image,
            Label   => (if Chosen.Options (Item) then "[x] " else "[ ] ") & Option_Title (Item),
            Enabled => Free and then (Item /= Settings.Propagate_Deletes or else Chosen.Options (Settings.Two_Way)),
            Name    => Option_Title (Item) & (if Chosen.Options (Item) then ", on" else ", off")));
   begin
      Add_Text (Result, (if Paused then "Sync paused. Last result: " else "Last sync result: ") & To_String (Status),
                Columns);
      if Status_Error /= "" then
         Add_Text (Result, To_String (Status_Error), Columns, Form.Failed);
      end if;
      Add_Text (Result, To_String (State_Folder), Columns, Form.Muted);
      Add_Row (Result, [Button (Pause_Key, "Pause", Ready and then not Paused),
                        Button (Resume_Key, "Resume", Ready and then Paused),
                        Button (Refresh_Key, "Refresh", Ready)]);
      for Item in Settings.Field loop
         Cells.Clear;
         Cells.Append (Text_Cell (Field_Title (Item), Columns => 24));
         Cells.Append
           (Form.Cell'(Key     => To_Unbounded_String (Field_Prefix & Item'Image),
                       Name    => To_Unbounded_String (Field_Title (Item)),
                       Kind    => Form.Entry_Field,
                       Value   => Chosen.Texts (Item),
                       Enabled => Free,
                       others  => <>));
         if Item not in Settings.Remote then
            Cells.Append (Button (Browse_Prefix & Item'Image, "Browse", Free, "Browse for " & Field_Title (Item)));
         end if;
         Add_Row (Result, Cells, Line_Above => Item = Settings.Field'First);
      end loop;
      Add_Row (Result, [Option_Cell (Settings.Two_Way), Option_Cell (Settings.Propagate_Deletes)]);
      Add_Row (Result, [Option_Cell (Settings.Queue_Offline), Option_Cell (Settings.Detect_Renames)]);
      Add_Row (Result, [Option_Cell (Settings.Resume), Option_Cell (Settings.Notify)]);
      Cells.Clear;
      Cells.Append (Text_Cell ("Conflicts", Columns => 24));
      Cells.Append
        (Form.Cell'(Key     => To_Unbounded_String (Policy_Key),
                    Name    => To_Unbounded_String ("Conflicts"),
                    Kind    => Form.Choice,
                    Chosen  => Settings.Conflict_Policy'Pos (Chosen.Policy) + 1,
                    Enabled => Free,
                    others  => <>));
      for Item in Settings.Conflict_Policy loop
         Cells (2).Options.Append (To_Unbounded_String (Policy_Title (Item)));
      end loop;
      Cells (2).Value := Cells (2).Options (Cells (2).Chosen);
      Add_Row (Result, Cells);
      Add_Text (Result, To_String (Log), Columns, Line_Above => True);
      Add_Row (Result,
               [Button (Save_Key, "Save settings", Free), Button (Preview_Key, "Preview", Free),
                Button (Sync_Key, "Sync once", Free and then not Reviewed.Is_Empty)],
               At_End => True);
      Add_Row (Result,
               [Button (Service_Preview_Key, "Preview service", Free),
                Button (Service_Install_Key, "Install service", Free)],
               At_End => True);
      return Result;
   end Main_Rows;

   function Browser_Rows (Columns : Positive) return Form.Row_Vectors.Vector is
      Result : Form.Row_Vectors.Vector;
      Number : Natural := 0;
   begin
      Add_Text (Result, To_String (Browse_Folder), Columns);
      if Browse_Error /= "" then
         Add_Text (Result, To_String (Browse_Error), Columns, Form.Failed);
      end if;
      Add_Row (Result, [Button (Entry_Prefix & "0", "..", Name => "Parent folder")]);
      for Name of Folders loop
         Number := Number + 1;
         Add_Row (Result, [Button (Entry_Prefix & Ada.Strings.Fixed.Trim (Number'Image, Ada.Strings.Left),
                                   Drawable (Name) & "/")]);
      end loop;
      for Name of Files loop
         Number := Number + 1;
         Add_Row (Result, [Button (Entry_Prefix & Ada.Strings.Fixed.Trim (Number'Image, Ada.Strings.Left),
                                   Drawable (Name))]);
      end loop;
      if Browsing in Settings.Local then
         Add_Row (Result, [Button (Cancel_Key, "Cancel"), Button (Choose_Folder_Key, "Choose this folder")],
                  At_End => True);
      else
         Add_Row (Result, [Button (Cancel_Key, "Cancel")], At_End => True);
      end if;
      return Result;
   end Browser_Rows;

   function Rows (Columns : Positive) return Form.Row_Vectors.Vector is
      Result : Form.Row_Vectors.Vector;
   begin
      case Shown is
         when Main =>
            return Main_Rows (Columns);
         when Browser =>
            return Browser_Rows (Columns);
         when Question =>
            Add_Text (Result, To_String (Question_Text), Columns);
            Add_Row (Result, [Button (Cancel_Key, "Cancel"), Button (Confirm_Key, To_String (Question_Yes))],
                     At_End => True);
            return Result;
      end case;
   end Rows;

   function Title return String is
     (case Shown is
         when Main     => "Proton Drive sync",
         when Question => "Confirm",
         when Browser  => "Choose: " & Field_Title (Browsing));

   --------------
   -- Commands --
   --------------

   procedure Start_Status (Flag : String) is
   begin
      Commands.Start
        (Commands.Status_Lane, To_String (Backup_Program), [To_Unbounded_String (Flag), State_Folder],
         Timeout_Ms => Status_Timeout);
   end Start_Status;

   procedure Refresh is
   begin
      if not Commands.Busy (Commands.Status_Lane) then
         Status_Error := Null_Unbounded_String;
         Start_Status ("--sync-status");
      end if;
   end Refresh;

   procedure Set_Pause (Flag : String) is
   begin
      if not Commands.Busy (Commands.Status_Lane) then
         Changing_Pause := True;
         Status_Error := Null_Unbounded_String;
         Start_Status (Flag);
      end if;
   end Set_Pause;

   --  Run Arguments as the long job What.
   procedure Start_Work (What : Job; Arguments : Words; Input : String := ""; Timeout_Ms : Natural := 0) is
   begin
      Current := What;
      Started := Arguments;
      Say (case What is
              when Preview => "Checking both sides...",
              when Sync    => "Syncing...",
              when others  => "Asking for the service configuration...");
      Commands.Start (Commands.Work_Lane, To_String (Backup_Program), Arguments, Input, Timeout_Ms);
   end Start_Work;

   procedure Start_Service (What : Job) is
   begin
      Start_Work
        (What,
         [To_Unbounded_String ("--sync-service"),
          To_Unbounded_String (if What = Service_Setup then "setup" else "preview"),
          To_Unbounded_String ("--advanced")],
         To_String (Answers), Service_Timeout);
   end Start_Service;

   procedure Ask (Text, Yes : String; What : Job) is
   begin
      Question_Text := To_Unbounded_String (Text);
      Question_Yes := To_Unbounded_String (Yes);
      After_Yes := What;
      Shown := Question;
   end Ask;

   function Deletion_Note return String is
     (if Chosen.Options (Settings.Propagate_Deletes)
      then ASCII.LF & "Deletion propagation is enabled. Confirm that your local folder is mounted."
      else "");

   procedure Press_Sync is
   begin
      if Settings.Arguments (Chosen, To_String (State_Folder)) /= Reviewed then
         raise Settings.Invalid with "Preview the current settings first.";
      elsif Settings.Paused (To_String (State_Folder)) then
         raise Settings.Invalid with "Resume sync before applying changes.";
      end if;
      Ask ("Apply sync changes now?" & ASCII.LF
           & "Files may have changed since the preview. Backup checks both sides again." & Deletion_Note,
           "Sync once", Sync);
   end Press_Sync;

   procedure Confirm is
      What : constant Job := After_Yes;
   begin
      Shown := Main;
      After_Yes := Nothing;
      if What = Sync then
         declare
            Arguments : constant Words := Reviewed;
         begin
            Forget_Reviews;
            Start_Work (Sync, Arguments);
         end;
      elsif What = Service_Setup then
         Forget_Reviews;
         Start_Service (Service_Setup);
      end if;
   end Confirm;

   procedure Finish_Work (Item : Commands.Result) is
      What : constant Job := Current;
      Text : constant String := To_String (Item.Output);
   begin
      Current := Nothing;
      case What is
         when Nothing =>
            null;
         when Preview | Sync =>
            if What = Preview and then Item.Success then
               --  The last argument is --dry-run.
               Started.Delete_Last;
               Reviewed := Started;
            end if;
            Say ((if Item.Success then "Completed" else "Failed") & ASCII.LF & Text);
            if What = Sync then
               Refresh;
            end if;
         when Service_Preview | Service_Check | Service_Setup =>
            if Item.Timed_Out then
               Say ("The service command timed out. Check the service status before retrying.");
            elsif not Item.Success then
               Say (if Text = "" then "The service command failed. Check the service status before retrying."
                    else Text);
            elsif What = Service_Setup then
               Say (Text);
            else
               declare
                  Same : constant Boolean :=
                    Review_Answers = Answers and then Review_Preview = Item.Output and then Answers /= "";
               begin
                  Review_Answers := Answers;
                  Review_Preview := Item.Output;
                  Say ("Background sync every five minutes." & ASCII.LF & Text);
                  if What = Service_Check then
                     if Same then
                        Ask ("Install and enable sync every five minutes for this account?"
                             & (if Hostkit.Host.Current = Hostkit.Host.MacOS
                                then ASCII.LF & "Sync starts immediately." else "")
                             & Deletion_Note,
                             "Install", Service_Setup);
                     else
                        Say ("Review the current service configuration, then choose Install service again."
                             & ASCII.LF & Text);
                     end if;
                  end if;
               end;
            end if;
      end case;
   end Finish_Work;

   procedure Finish_Status (Item : Commands.Result) is
   begin
      if Changing_Pause then
         Changing_Pause := False;
         if not Item.Success then
            Status_Error :=
              To_Unbounded_String ("Could not change the pause state. Check the permissions of the state folder.");
         end if;
         Start_Status ("--sync-status");
      else
         Status := (if Item.Success
                    then Trim (Item.Output, Ada.Strings.Maps.To_Set (" " & ASCII.LF & ASCII.CR),
                               Ada.Strings.Maps.To_Set (" " & ASCII.LF & ASCII.CR))
                    else To_Unbounded_String (Last_Result));
      end if;
   end Finish_Status;

   function Update return Boolean is
      Item  : Commands.Result;
      Found : Boolean;
      Any   : Boolean := False;
   begin
      Commands.Take (Commands.Work_Lane, Item, Found);
      if Found then
         Finish_Work (Item);
         Any := True;
      end if;
      Commands.Take (Commands.Status_Lane, Item, Found);
      if Found then
         Finish_Status (Item);
         Any := True;
      end if;
      return Any;
   end Update;

   --------------
   -- Browsing --
   --------------

   procedure List (Folder : String) is
      Search : FS.Search_Type;
      Item   : FS.Directory_Entry_Type;
   begin
      Folders.Clear;
      Files.Clear;
      Browse_Error := Null_Unbounded_String;
      Browse_Folder := To_Unbounded_String (Folder);
      FS.Start_Search (Search, Folder, "");
      while FS.More_Entries (Search) loop
         FS.Get_Next_Entry (Search, Item);
         if Natural (Folders.Length) + Natural (Files.Length) >= Most_Entries then
            Browse_Error := To_Unbounded_String ("This folder has more entries. Type the path instead.");
            exit;
         end if;
         begin
            if FS.Simple_Name (Item) in "." | ".." then
               null;
            elsif FS.Kind (Item) = FS.Directory then
               Folders.Include (FS.Simple_Name (Item));
            elsif FS.Kind (Item) = FS.Ordinary_File and then Browsing not in Settings.Local then
               Files.Include (FS.Simple_Name (Item));
            end if;
         exception
            when FS.Name_Error | FS.Use_Error =>
               null;  --  Deleted in the meantime.
         end;
      end loop;
      FS.End_Search (Search);
   exception
      when FS.Name_Error | FS.Use_Error =>
         Browse_Error := To_Unbounded_String ("Cannot read this folder.");
   end List;

   procedure Browse (Item : Settings.Field) is
      Path : constant String := To_String (Chosen.Texts (Item));
      Home : constant String := Hostkit.Fs.Home_Directory;
   begin
      Browsing := Item;
      Shown := Browser;
      if Path /= "" and then FS.Exists (Path) then
         List (if FS.Kind (Path) = FS.Directory then FS.Full_Name (Path)
               else FS.Containing_Directory (FS.Full_Name (Path)));
      else
         List (if Home = "" then FS.Current_Directory else Home);
      end if;
   exception
      when FS.Name_Error | FS.Use_Error =>
         List (FS.Current_Directory);
   end Browse;

   procedure Choose (Path : String) is
   begin
      Chosen.Texts (Browsing) := To_Unbounded_String (Path);
      Forget_Reviews;
      Shown := Main;
   end Choose;

   --  The name with a place in Names, or "".
   function Name_At (Names : Name_Sets.Set; Place : Integer) return String is
      Index : Natural := 0;
   begin
      for Name of Names loop
         Index := Index + 1;
         if Index = Place then
            return Name;
         end if;
      end loop;
      return "";
   end Name_At;

   --  Number counts the folders and then the files. 0 is the parent folder.
   procedure Open_Entry (Number : Natural) is
      Here   : constant String := To_String (Browse_Folder);
      Folder : constant String := Name_At (Folders, Number);
      File   : constant String := Name_At (Files, Number - Natural (Folders.Length));
   begin
      if Number = 0 then
         List (FS.Containing_Directory (Here));
      elsif Folder /= "" then
         List (FS.Compose (Here, Folder));
      elsif File /= "" then
         Choose (FS.Compose (Here, File));
      end if;
   exception
      when FS.Name_Error | FS.Use_Error =>
         null;  --  The root has no parent folder.
   end Open_Entry;

   function Go_Back return Boolean is
   begin
      if Shown = Main then
         return False;
      end if;
      Shown := Main;
      After_Yes := Nothing;
      return True;
   end Go_Back;

   -----------
   -- Input --
   -----------

   procedure Press (Key : String) is
      State : constant String := To_String (State_Folder);

      function Is_Key (Prefix : String) return Boolean is
        (Key'Length > Prefix'Length and then Key (Key'First .. Key'First + Prefix'Length - 1) = Prefix);

      function Rest (Prefix : String) return String is (Key (Key'First + Prefix'Length .. Key'Last));

      Ignored : Boolean;
   begin
      if Key = Cancel_Key then
         Ignored := Go_Back;
      elsif Key = Confirm_Key then
         Confirm;
      elsif Key = Choose_Folder_Key then
         Choose (To_String (Browse_Folder));
      elsif Is_Key (Entry_Prefix) then
         Open_Entry (Natural'Value (Rest (Entry_Prefix)));
      elsif Key = Pause_Key then
         Set_Pause ("--sync-pause");
      elsif Key = Resume_Key then
         Set_Pause ("--sync-resume");
      elsif Key = Refresh_Key then
         Refresh;
      elsif Working then
         null;  --  The other controls wait for the running command.
      elsif Is_Key (Browse_Prefix) then
         Browse (Settings.Field'Value (Rest (Browse_Prefix)));
      elsif Is_Key (Option_Prefix) then
         declare
            Item : constant Settings.Option := Settings.Option'Value (Rest (Option_Prefix));
         begin
            Chosen.Options (Item) := not Chosen.Options (Item);
            if not Chosen.Options (Settings.Two_Way) then
               Chosen.Options (Settings.Propagate_Deletes) := False;
            end if;
            Forget_Reviews;
         end;
      elsif Key = Save_Key then
         Settings.Save (Chosen, State);
         Say ("Saved the settings. This does not change a background service.");
      elsif Key = Preview_Key then
         Forget_Reviews;
         declare
            Arguments : Words := Settings.Arguments (Chosen, State);
         begin
            Arguments.Append (To_Unbounded_String ("--dry-run"));
            Start_Work (Preview, Arguments);
         end;
      elsif Key = Sync_Key then
         Press_Sync;
      elsif Key in Service_Preview_Key | Service_Install_Key then
         Answers := To_Unbounded_String (Settings.Service_Answers (Chosen, State));
         Start_Service (if Key = Service_Install_Key then Service_Check else Service_Preview);
      end if;
   exception
      when Error : Settings.Invalid =>
         Forget_Reviews;
         Say (Ada.Exceptions.Exception_Message (Error));
   end Press;

   procedure Apply (Change : Form.Change) is
      Key : constant String := To_String (Change.Key);
   begin
      case Change.Kind is
         when Form.Nothing =>
            null;
         when Form.Pressed =>
            Press (Key);
         when Form.Option_Chosen =>
            if Key = Policy_Key and then Change.Option in 1 .. Settings.Conflict_Policy'Pos
                                                                 (Settings.Conflict_Policy'Last) + 1
            then
               Chosen.Policy := Settings.Conflict_Policy'Val (Change.Option - 1);
               Forget_Reviews;
            end if;
         when Form.Text_Changed =>
            for Item in Settings.Field loop
               if Key = Field_Prefix & Item'Image then
                  Chosen.Texts (Item) := Change.Text;
                  Forget_Reviews;
               end if;
            end loop;
      end case;
   end Apply;

   procedure Open (Program, State : String) is
   begin
      Backup_Program := To_Unbounded_String (Program);
      State_Folder := To_Unbounded_String (State);
      Chosen := (others => <>);
      Shown := Main;
      Forget_Reviews;
      Say ("Preview your settings before syncing. Credentials come from the environment of this program.");
      begin
         Chosen := Settings.Load (State);
      exception
         when Error : Settings.Invalid =>
            Say (Ada.Exceptions.Exception_Message (Error));
      end;
      Refresh;
   end Open;
end Backup.Desktop_View;
