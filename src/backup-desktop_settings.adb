with Ada.Directories;
with Ada.IO_Exceptions;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Hostkit.Metadata;
with Backup.Private_Files;
with Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Jsonlib.Serializers;
with Project_Tools.Files;

package body Backup.Desktop_Settings is
   package FS renames Ada.Directories;
   package JSON renames Jsonlib.Documents;
   use Ada.Strings.Unbounded;
   use type FS.File_Kind;
   use type FS.File_Size;
   use type JSON.Value_Kind;

   function Field_Key (Item : Field) return String is
     (case Item is
         when Session => "session",
         when Local   => "local",
         when Remote  => "remote",
         when Ignore  => "ignore");

   function Flag (Item : Option) return String is
     (case Item is
         when Two_Way           => "--two-way",
         when Queue_Offline     => "--queue-offline",
         when Detect_Renames    => "--detect-renames",
         when Propagate_Deletes => "--propagate-deletes",
         when Resume            => "--remote-resume",
         when Notify            => "--notify");

   function Policy_Name (Item : Conflict_Policy) return String is
     (case Item is
         when Report        => "report",
         when Keep_Both     => "keep-both",
         when Prefer_Local  => "prefer-local",
         when Prefer_Remote => "prefer-remote");

   --  The policy as sync-desktop.json has it.
   function Policy_Key (Item : Conflict_Policy) return String is
     (if Item = Report then "report" else "--" & Policy_Name (Item));

   --  Without bits for other users, where the system has such bits. Windows
   --  takes the access of the folder that the user chose.
   function Is_Private (Path : String) return Boolean is
     (not Hostkit.Fs.Is_Link (Path)
      and then (not Hostkit.Metadata.Mode_Bits_Are_Native
                or else Hostkit.Metadata.Private_To_Current_User (Path)));

   function State_Problem (State : String) return String is
     (if FS.Exists (State) and then FS.Kind (State) = FS.Directory and then Is_Private (State) then ""
      else "Choose a private state folder that belongs to your account (mode 0700).");

   function Valid_Remote (Path : String) return Boolean is
      First : Positive := Path'First;
   begin
      if (Path'Length >= 12 and then Path (Path'First .. Path'First + 11) = "protondrive:")
        or else (for some Ch of Path => Ch < ' ' or else Ch = '\')
      then
         return False;
      end if;
      for Index in Path'First .. Path'Last + 1 loop
         if Index > Path'Last or else Path (Index) = '/' then
            if Path (First .. Index - 1) in "" | "." | ".." then
               return False;
            end if;
            First := Index + 1;
         end if;
      end loop;
      return True;
   end Valid_Remote;

   function Path_Problem (Item : Settings; Which : Field) return String is
      Path : constant String := To_String (Item.Texts (Which));
      Want : constant FS.File_Kind := (if Which = Local then FS.Directory else FS.Ordinary_File);
   begin
      if Which = Ignore and then Path = "" then
         return "";
      elsif (for some Ch of Path => Ch < ' ') then
         return "Control characters are not allowed in paths.";
      elsif Path /= "" and then GNAT.OS_Lib.Is_Absolute_Path (Path) and then not Hostkit.Fs.Is_Link (Path)
        and then FS.Exists (Path) and then FS.Kind (Path) = Want
      then
         return "";
      end if;
      return (case Which is
                 when Session => "Choose the full path of an existing encrypted session file.",
                 when Local   => "Choose the full path of an existing local folder.",
                 when others  => "Choose the full path of an existing ignore file, or none.");
   exception
      when FS.Name_Error | FS.Use_Error =>
         return "Cannot read " & Path;
   end Path_Problem;

   function Problem (Item : Settings; State : String) return String is
   begin
      if State_Problem (State) /= "" then
         return State_Problem (State);
      end if;
      for Which in Field loop
         if Which /= Remote and then Path_Problem (Item, Which) /= "" then
            return Path_Problem (Item, Which);
         end if;
      end loop;
      if not Valid_Remote (To_String (Item.Texts (Remote))) then
         return "Enter a folder relative to My Files, for example Documents/Projects.";
      elsif not Item.Options (Two_Way) and then Item.Options (Propagate_Deletes) then
         return "Deletion propagation requires two-way sync.";
      elsif not Item.Options (Two_Way) and then Item.Policy in Keep_Both | Prefer_Remote then
         return "This conflict policy requires two-way sync.";
      end if;
      return "";
   end Problem;

   procedure Check (Item : Settings; State : String) is
      Text : constant String := Problem (Item, State);
   begin
      if Text /= "" then
         raise Invalid with Text;
      end if;
   end Check;

   function Arguments (Item : Settings; State : String) return Hostkit.String_Vectors.Vector is
      Result : Hostkit.String_Vectors.Vector;

      procedure Add (Text : String) is
      begin
         Result.Append (To_Unbounded_String (Text));
      end Add;
   begin
      Check (Item, State);
      Add ("--sync-tree");
      Add ("--native");
      Add (To_String (Item.Texts (Session)));
      Add ("--remote");
      Add ("protondrive://my-files/" & To_String (Item.Texts (Remote)));
      Add (To_String (Item.Texts (Local)));
      Add (State);
      for Choice in Option loop
         if Item.Options (Choice) then
            Add (Flag (Choice));
         end if;
      end loop;
      if Item.Texts (Ignore) /= "" then
         Add ("--sync-ignore");
         Add (To_String (Item.Texts (Ignore)));
      end if;
      if Item.Policy /= Report then
         Add (Policy_Key (Item.Policy));
      end if;
      return Result;
   end Arguments;

   function Service_Answers (Item : Settings; State : String) return String is
      Result : Unbounded_String;

      procedure Add (Text : String) is
      begin
         Append (Result, Text & ASCII.LF);
      end Add;
   begin
      Check (Item, State);
      if (for some Ch of State => Ch < ' ') then
         raise Invalid with "Control characters are not allowed in paths.";
      end if;
      Add (To_String (Item.Texts (Session)));
      Add (To_String (Item.Texts (Local)));
      Add (State);
      Add (To_String (Item.Texts (Remote)));
      for Choice in Option loop
         Add (if Item.Options (Choice) then "y" else "n");
      end loop;
      Add (To_String (Item.Texts (Ignore)));
      Add (Policy_Name (Item.Policy));
      return To_String (Result);
   end Service_Answers;

   function To_JSON (Item : Settings) return String is
      Doc   : JSON.Document;
      Top   : constant JSON.Node := JSON.New_Object (Doc);
      Flags : constant JSON.Node := JSON.New_Array (Doc);
   begin
      for Which in Field loop
         JSON.Set_Member (Doc, Top, Field_Key (Which), JSON.New_String (Doc, To_String (Item.Texts (Which))));
      end loop;
      for Choice in Option loop
         if Item.Options (Choice) then
            JSON.Append (Doc, Flags, JSON.New_String (Doc, Flag (Choice)));
         end if;
      end loop;
      JSON.Set_Member (Doc, Top, "flags", Flags);
      JSON.Set_Member (Doc, Top, "policy", JSON.New_String (Doc, Policy_Key (Item.Policy)));
      JSON.Set_Root (Doc, Top);
      return Jsonlib.Serializers.To_String (Doc);
   end To_JSON;

   procedure Save (Item : Settings; State : String) is
      Path : constant String := State & "/" & File_Name;
      Temp : constant String := Path & ".new";
   begin
      Check (Item, State);
      --  This also replaces a file that a crash left.
      if not Backup.Private_Files.Reserve (Temp) then
         raise Invalid with "Cannot write to " & State;
      end if;
      Project_Tools.Files.Write_Raw_File (Temp, To_JSON (Item));
      if not Hostkit.Fs.Replace_File (Temp, Path) then
         raise Invalid with "Cannot replace " & Path;
      end if;
   exception
      when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error | Ada.IO_Exceptions.Device_Error =>
         raise Invalid with "Cannot write to " & State;
   end Save;

   function From_JSON (Text : String) return Settings is
      Doc    : JSON.Document;
      Error  : Jsonlib.Errors.Error_Info;
      Result : Settings;

      procedure Require (Condition : Boolean) is
      begin
         if not Condition then
            raise Invalid with "The saved settings are damaged. Choose them again and save.";
         end if;
      end Require;

      function Member_Text (Name : String) return String is
         Node : constant JSON.Node := JSON.Member (Doc, JSON.Root (Doc), Name);
      begin
         Require (JSON.Is_Present (Node) and then JSON.Kind (Doc, Node) = JSON.String_Value);
         return JSON.As_String (Doc, Node);
      end Member_Text;

      Flags : JSON.Node;
      Found : Boolean;
   begin
      Jsonlib.Parsers.Parse (Text, Doc, Error);
      Require (not Jsonlib.Errors.Failed (Error)
               and then JSON.Kind (Doc, JSON.Root (Doc)) = JSON.Object_Value);
      for Which in Field loop
         Result.Texts (Which) := To_Unbounded_String (Member_Text (Field_Key (Which)));
      end loop;
      Flags := JSON.Member (Doc, JSON.Root (Doc), "flags");
      Require (JSON.Is_Present (Flags) and then JSON.Kind (Doc, Flags) = JSON.Array_Value);
      for Index in 1 .. JSON.Length (Doc, Flags) loop
         Require (JSON.Kind (Doc, JSON.Element (Doc, Flags, Index)) = JSON.String_Value);
         Found := False;
         for Choice in Option loop
            if Flag (Choice) = JSON.As_String (Doc, JSON.Element (Doc, Flags, Index)) then
               Result.Options (Choice) := True;
               Found := True;
            end if;
         end loop;
         Require (Found);
      end loop;
      Found := False;
      for Choice in Conflict_Policy loop
         if Policy_Key (Choice) = Member_Text ("policy") then
            Result.Policy := Choice;
            Found := True;
         end if;
      end loop;
      Require (Found);
      return Result;
   end From_JSON;

   function Load (State : String) return Settings is
      Path : constant String := State & "/" & File_Name;
   begin
      if State_Problem (State) /= "" then
         raise Invalid with State_Problem (State);
      elsif Hostkit.Fs.Entry_Is_Absent (Path) then
         return (others => <>);
      elsif not Is_Private (Path) or else FS.Kind (Path) /= FS.Ordinary_File or else FS.Size (Path) > 65_536 then
         raise Invalid with "The saved settings are not a private file of your account: " & Path;
      end if;
      return From_JSON (Project_Tools.Files.Read_Raw_File (Path));
   exception
      when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error | Ada.IO_Exceptions.Device_Error =>
         raise Invalid with "Cannot read " & Path;
   end Load;

   function Paused (State : String) return Boolean is
     (not Hostkit.Fs.Entry_Is_Absent (State & "/sync.paused"));
end Backup.Desktop_Settings;
