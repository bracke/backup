with Backup.Ignore;
with Project_Tools.Files;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Text_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Hostkit.Process;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Hostkit.Host;
with Hostkit.Metadata;
with Project_Tools.Processes;
with Proton_Drive.Accounts;

package body Backup.Proton_Services is
   package FS renames Ada.Directories;
   package Env renames Ada.Environment_Variables;
   package Proc renames Project_Tools.Processes;
   use Ada.Text_IO;
   use type FS.File_Kind;
   Invalid : exception;
   package Host renames Hostkit.Host;
   use type Host.Kind;
   Unit_Name : constant String := "backup-proton-sync.service";
   Label : constant String := "local.backup.proton-sync";
   Task_Name : constant String := "Backup Proton Sync";

   function Directory return String is
     (case Host.Current is
         when Host.Windows => Env.Value ("LOCALAPPDATA") & "/backup",
         when Host.MacOS => Env.Value ("HOME") & "/Library/LaunchAgents",
         when others => Env.Value ("XDG_CONFIG_HOME", Env.Value ("HOME") & "/.config") & "/systemd/user");

   function Unit_Path return String is
     (Directory & "/" & (case Host.Current is
                            when Host.Windows => "proton-sync.xml",
                            when Host.MacOS => Label & ".plist",
                            when others => Unit_Name));

   function XML (Value : String) return String is
      use Ada.Strings.Unbounded;
      Result : Unbounded_String;
   begin
      for C of Value loop
         case C is
            when '&' => Append (Result, "&amp;");
            when '<' => Append (Result, "&lt;");
            when '>' => Append (Result, "&gt;");
            when '"' => Append (Result, "&quot;");
            when others =>
               if C < ' ' then
                  raise Invalid;
               end if;
               Append (Result, C);
         end case;
      end loop;
      return To_String (Result);
   end XML;

   function Control (Verb : String) return Boolean is
      use Proc;
      function Invoke (Program : String; Args : Argument_Items) return Boolean is
        (Run_Status ("Proton sync service", FS.Current_Directory, Program, Arguments (Args), True) = 0);
   begin
      case Host.Current is
         when Host.MacOS =>
            declare
               User : Natural;
               function Launch (Args : Argument_Items) return Boolean is (Invoke ("/bin/launchctl", Args));
            begin
               if not Hostkit.Process.Current_User_Id (User) then
                  return False;
               end if;
               declare
                  Domain : constant String := "gui/" & Ada.Strings.Fixed.Trim (User'Image, Ada.Strings.Both);
                  Service : constant Proc.Unbounded_String := Argument (Domain & "/" & Label);
               begin
                  if Verb = "setup" then
                     return Launch ([Argument ("bootstrap"), Argument (Domain), Argument (Unit_Path)]);
                  elsif Verb = "stop" then
                     return Launch ([Argument ("kill"), Argument ("SIGTERM"), Service]);
                  elsif Verb = "restart" then
                     return Launch ([Argument ("kickstart"), Argument ("-k"), Service]);
                  end if;
                  return Launch ([Argument ((if Verb = "status" then "print"
                                             elsif Verb = "start" then "kickstart" else Verb)), Service]);
               end;
            end;
         when Host.Windows =>
            declare
               Program : constant String := Env.Value ("SystemRoot") & "\System32\schtasks.exe";
               Name : constant Proc.Unbounded_String := Argument (Task_Name);
               function Tasks (Args : Argument_Items) return Boolean is (Invoke (Program, Args));
            begin
               if Verb = "setup" then
                  return Tasks ([Argument ("/Create"), Argument ("/TN"), Name, Argument ("/XML"),
                                 Argument (Unit_Path)]);
               elsif Verb in "enable" | "disable" then
                  return Tasks ([Argument ("/Change"), Argument ("/TN"), Name, Argument ("/" & Verb)]);
               elsif Verb = "restart" then
                  return Control ("stop") and then Control ("start");
               end if;
               return Tasks ([Argument ((if Verb = "status" then "/Query" elsif Verb = "stop" then "/End" else "/Run")),
                              Argument ("/TN"), Name]);
            end;
         when Host.Linux =>
            return Invoke ("/usr/bin/systemctl",
                           [Argument ("--user"), Argument ((if Verb = "setup" then "enable" else Verb)),
                            Argument (Unit_Name)]);
         when Host.Unsupported => return False;
      end case;
   end Control;

   function Quote (Value : String) return String is
   begin
      if Value = "" or else (for some C of Value => C < ' ' or else C in ASCII.DEL | '"' | '\' | '$' | '%') then
         raise Invalid;
      end if;
      return """" & Value & """";
   end Quote;

   function Ask (Text : String) return String is
   begin
      Put (Text & " > ");
      Flush;
      return Get_Line;
   end Ask;

   function Credentials (Platform : Host.Kind) return String is
      Key : constant String := Env.Value ("BACKUP_PROTON_SESSION_KEY_FILE", "");
      Mailbox : constant String := Env.Value ("BACKUP_PROTON_MAILBOX_PASSWORD_FILE", "");
      Account : constant String := Env.Value ("BACKUP_PROTON_KEYRING_ACCOUNT", "");

      function Setting (Name, Value : String) return String is
        (if Platform = Host.MacOS then "<key>BACKUP_PROTON_" & Name & "</key><string>" & XML (Value) & "</string>"
         elsif Platform = Host.Windows then ""
         else "Environment=" & Quote ("BACKUP_PROTON_" & Name & "=" & Value) & ASCII.LF);
   begin
      if Account /= "" and then Key = "" and then Mailbox = "" then
         return Setting ("KEYRING_ACCOUNT", Account);
      elsif Account = "" and then Key /= "" and then Mailbox /= "" then
         return Setting ("SESSION_KEY_FILE", FS.Full_Name (Key)) &
           Setting ("MAILBOX_PASSWORD_FILE", FS.Full_Name (Mailbox));
      end if;
      Put_Line (Standard_Error, "Set BACKUP_PROTON_KEYRING_ACCOUNT or both credential file variables first.");
      raise Invalid;
   end Credentials;

   function Configure (Platform : Host.Kind; Advanced : Boolean) return String is
      use Ada.Strings.Unbounded;
      function Toggle (Prompt : String; Default : Boolean := False) return Boolean is
         Answer : constant String :=
           (if Advanced then Ask (Prompt & (if Default then " [Y/n]" else " [y/N]")) else "");
      begin
         if Answer not in "" | "y" | "Y" | "n" | "N" then
            raise Invalid;
         end if;
         return (if Answer = "" then Default else Answer in "y" | "Y");
      end Toggle;

      Settings : constant String := Credentials (Platform);
      Session : constant String := Ask ("Existing encrypted session file");
      Root : constant String := Ask ("Local folder");
      State : constant String := Ask ("Private state folder");
      Remote : constant String := Ask ("Folder relative to My Files");
      Direction : constant String := Ask ("Sync both ways? [y/N]");
      Both : constant Boolean := Direction in "y" | "Y";
      Queue : constant Boolean := Toggle ("Queue offline changes?", True);
      Detect_Renames : constant Boolean := Toggle ("Detect renames?");
      Deletes : constant Boolean := Toggle ("Propagate deletions?");
      Resume : constant Boolean := Toggle ("Resume transfers?");
      Notify : constant Boolean := Toggle ("Notify on changes?");
      Ignore : constant String := (if Advanced then Ask ("Ignore file (optional)") else "");
      Conflict : constant String :=
        (if Advanced then Ask ("Conflict policy (report, prefer-local, prefer-remote, keep-both)") else "");
      LF : constant Character := ASCII.LF;

      procedure Check_Paths is
         use type FS.File_Size;
         use type Backup.Ignore.Parse_Status;
         package Paths renames Hostkit.Fs;
         Base : constant String := Paths.Canonical_Path (Root);
         Cache : constant String := Paths.Canonical_Path (State);
         function Inside (Path : String) return Boolean is
           (Path /= "" and then Paths.Is_Same_Or_Inside (Paths.Canonical_Path (Path), Base));
         Rules : Backup.Ignore.Rule_Vectors.Vector;
         Problems : Backup.Ignore.Diagnostic_Vectors.Vector;
      begin
         if Base'Length <= 1 or else Cache = "" or else Paths.Is_Same_Or_Inside (Base, Cache)
           or else Inside (State) or else Inside (Session)
           or else Inside (Env.Value ("BACKUP_PROTON_SESSION_KEY_FILE", ""))
           or else Inside (Env.Value ("BACKUP_PROTON_MAILBOX_PASSWORD_FILE", ""))
         then
            Put_Line (Standard_Error, "Keep state, session and credentials separate from the local sync folder.");
            raise Invalid;
         end if;
         if Ignore /= "" and then
           (Inside (Ignore) or else FS.Size (Ignore) > 1_048_576 or else
            Backup.Ignore.Parse_Text (Ignore, Project_Tools.Files.Read_Raw_File (Ignore), Rules, Problems)
              /= Backup.Ignore.Parse_Ok)
         then
            Put_Line (Standard_Error, "Choose a valid ignore file outside the local sync folder.");
            raise Invalid;
         end if;
      end Check_Paths;

      function Options (Arg : not null access function (Value : String) return String) return String is
         Result : Unbounded_String;
         procedure Add (Value : String) is
         begin
            if Platform /= Host.MacOS then
               Append (Result, " ");
            end if;
            Append (Result, (if Platform = Host.MacOS then Arg (Value) else Value));
         end Add;
      begin
         if Queue then
            Add ("--queue-offline");
         end if;
         if Detect_Renames then
            Add ("--detect-renames");
         end if;
         if Deletes then
            Add ("--propagate-deletes");
         end if;
         if Resume then
            Add ("--remote-resume");
         end if;
         if Notify then
            Add ("--notify");
         end if;
         if Ignore /= "" then
            Add ("--sync-ignore");
            Append (Result, (if Platform = Host.MacOS then "" else " ") & Arg (FS.Full_Name (Ignore)));
         end if;
         if Conflict not in "" | "report" then
            Add ("--" & Conflict);
         end if;
         return To_String (Result);
      end Options;
   begin
      if Session = "" or else Root = "" or else State = ""
        or else not Proton_Drive.Accounts.Valid_Creation_Path (Remote)
        or else Conflict not in "" | "report" | "prefer-local" | "prefer-remote" | "keep-both"
        or else (not Both and then (Deletes or else Conflict in "prefer-remote" | "keep-both"))
        or else (Ignore /= "" and then (Hostkit.Fs.Is_Link (Ignore) or else FS.Kind (Ignore) /= FS.Ordinary_File))
        or else Direction not in "" | "y" | "Y" | "n" | "N"
        or else FS.Kind (Session) /= FS.Ordinary_File or else FS.Kind (Root) /= FS.Directory
        or else FS.Kind (State) /= FS.Directory or else not Hostkit.Metadata.Private_To_Current_User (State)
        or else Hostkit.Fs.Is_Link (Session) or else Hostkit.Fs.Is_Link (Root) or else Hostkit.Fs.Is_Link (State)
      then
         raise Invalid;
      end if;
      Check_Paths;
      if Platform = Host.MacOS then
         declare
            function Arg (Value : String) return String is ("<string>" & XML (Value) & "</string>");
         begin
            return "<?xml version=""1.0"" encoding=""UTF-8""?>" & LF &
              "<plist version=""1.0""><dict><key>Label</key>" & Arg (Label) &
              "<key>ProgramArguments</key><array>" & Arg (Host.Executable_Path) &
              Arg ("--sync-tree") & Arg ("--native") & Arg (FS.Full_Name (Session)) &
              Arg ("--remote") & Arg ("protondrive://my-files/" & Remote) & Arg (FS.Full_Name (Root)) &
              Arg (FS.Full_Name (State)) & (if Direction in "y" | "Y" then Arg ("--two-way") else "") &
              Options (Arg'Access) & Arg ("--watch") & Arg ("300") &
              "</array><key>EnvironmentVariables</key><dict>" & Settings & "</dict>" &
              "<key>RunAtLoad</key><true/><key>Umask</key><integer>63</integer></dict></plist>" & LF;
         end;
      elsif Platform = Host.Windows then
         declare
            User : constant String := XML (Env.Value ("USERDOMAIN") & "\" & Env.Value ("USERNAME"));
            function Arg (Value : String) return String is
            begin
               if (for some C of Value => C in '"' | '%') then
                  raise Invalid;
               end if;
               return "&quot;" & XML (Value) & "&quot;";
            end Arg;
         begin
            return "<?xml version=""1.0"" encoding=""UTF-8""?>" & LF &
              "<Task version=""1.2"" xmlns=""http://schemas.microsoft.com/windows/2004/02/mit/task"">" &
              "<Triggers><LogonTrigger><UserId>" & User & "</UserId></LogonTrigger></Triggers>" &
              "<Principals><Principal id=""Owner""><UserId>" & User & "</UserId>" &
              "<LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>" &
              "<Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>" &
              "<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>" &
              "<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>" &
              "<ExecutionTimeLimit>PT0S</ExecutionTimeLimit></Settings>" &
              "<Actions Context=""Owner""><Exec><Command>" & XML (Host.Executable_Path) &
              "</Command><Arguments>--sync-tree --native " & Arg (FS.Full_Name (Session)) &
              " --remote " & Arg ("protondrive://my-files/" & Remote) & " " & Arg (FS.Full_Name (Root)) &
              " " & Arg (FS.Full_Name (State)) & (if Direction in "y" | "Y" then " --two-way" else "") &
              Options (Arg'Access) & " --watch 300</Arguments></Exec></Actions></Task>" & LF;
         end;
      end if;
      return "[Unit]" & LF & "Description=Backup Proton Drive sync" & LF &
        "[Service]" & LF & "UMask=0077" & LF & "NoNewPrivileges=yes" & LF & Settings &
        "ExecStart=" & Quote (Hostkit.Host.Executable_Path) & " --sync-tree --native " &
        Quote (FS.Full_Name (Session)) &
        " --remote " & Quote ("protondrive://my-files/" & Remote) & " " & Quote (FS.Full_Name (Root)) &
        " " & Quote (FS.Full_Name (State)) & (if Direction in "y" | "Y" then " --two-way" else "") &
        Options (Quote'Access) & " --watch 300" & LF & "[Install]" & LF & "WantedBy=default.target" & LF;
   end Configure;

   procedure Install (Data : String) is
      use GNAT.OS_Lib;
      Path : constant String := Unit_Path;
      FD : File_Descriptor;
      Last : Integer;
      Closed : Boolean;
   begin
      if not Is_Absolute_Path (Path) or else not Hostkit.Fs.Entry_Is_Absent (Path) then
         Put_Line (Standard_Error, "Cannot install the unit. Check for an existing service file.");
         raise Invalid;
      end if;
      FS.Create_Path (Directory);
      FD := Create_New_File (Path, Binary);
      if FD = Invalid_FD then
         raise Invalid;
      end if;
      Last := Write (FD, Data'Address, Data'Length);
      Close (FD, Closed);
      if Last /= Data'Length or else not Closed then
         raise Invalid;
      end if;
      Put_Line ("Installed " & Path);
   end Install;

   function Run (Command : String; Advanced : Boolean := False) return Boolean is
   begin
      if Command in "setup" | "preview" | "preview-macos" | "preview-windows" then
         declare
            Data : constant String := Configure
              ((if Command = "preview-macos" then Host.MacOS
                elsif Command = "preview-windows" then Host.Windows else Host.Current), Advanced);
         begin
            New_Line;
            Put (Data);
            if Command /= "setup" then
               return True;
            end if;
            Install (Data);
            if Host.Current /= Host.MacOS then
               Put_Line ("Use --sync-service start to run it now.");
            end if;
            return Control ("setup");
         end;
      elsif not Advanced and then Command in "start" | "stop" | "restart" | "status" | "enable" | "disable" then
         return Control (Command);
      end if;
      Put_Line (Standard_Error, "Use --sync-service preview, setup, enable, disable, start, stop, restart or status.");
      return False;
   exception
      when others =>
         Put_Line (Standard_Error, "Check the paths, credential settings and user service availability.");
         return False;
   end Run;
end Backup.Proton_Services;
