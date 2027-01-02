with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Text_IO;

with Http_Client.Crypto;
with Hostkit.Fs;
with Hostkit.Process;
with Project_Tools.Files;
with Project_Tools.Processes;

with Backup.Encryption;
with Backup.Jobs;
with Backup.Jobs_Syntax;

package body Backup.Job_Schedules is
   use Ada.Strings.Unbounded;
   use type Backup.Encryption.Password_Source_Kind;
   use type Backup.Jobs.Job_Status;
   use type Hostkit.Host.Kind;

   package Env renames Ada.Environment_Variables;
   package Host renames Hostkit.Host;
   package Proc renames Project_Tools.Processes;

   LF : constant Character := ASCII.LF;
   Daily_Prefix    : constant String := "daily-at:";
   Interval_Prefix : constant String := "interval-hours:";

   type Timing is record
      Daily  : Boolean := False;
      Hour   : Natural := 0;
      Minute : Natural := 0;
      Every  : Natural := 0;
   end record;

   function Decimal (Value : Natural) return String is
     (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Both));

   function Two_Digits (Value : Natural) return String is
     ((if Value < 10 then "0" else "") & Decimal (Value));

   function Is_Daily (Schedule : String) return Boolean is
     (Backup.Jobs_Syntax.Starts_With (Schedule, Daily_Prefix));

   function Installable (Schedule : String) return Boolean is
     (Backup.Jobs_Syntax.Valid_Schedule_Metadata (Schedule)
      and then
        (Is_Daily (Schedule)
         or else
           (Backup.Jobs_Syntax.Starts_With (Schedule, Interval_Prefix)
            and then Backup.Jobs_Syntax.Parse_Natural_Text
              (Schedule (Schedule'First + Interval_Prefix'Length .. Schedule'Last)).Value
                <= Maximum_Interval)));

   function Timing_Of (Schedule : String) return Timing is
      Colon : constant Natural := Ada.Strings.Fixed.Index (Schedule, ":", Ada.Strings.Backward);
   begin
      if not Installable (Schedule) then
         raise Invalid_Registration;
      elsif Is_Daily (Schedule) then
         return
           (Daily  => True,
            Hour   => Natural'Value (Schedule (Schedule'First + Daily_Prefix'Length .. Colon - 1)),
            Minute => Natural'Value (Schedule (Colon + 1 .. Schedule'Last)),
            Every  => 0);
      end if;
      return (Every => Natural'Value (Schedule (Colon + 1 .. Schedule'Last)), others => <>);
   end Timing_Of;

   function Registration_Name (Job_File : String) return String is
      Full : constant String := Ada.Directories.Full_Name (Job_File);
      Base : String := Ada.Directories.Base_Name (Full);
   begin
      for C of Base loop
         if C not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' then
            C := '-';
         end if;
      end loop;
      return "backup-job-"
        & Base (Base'First .. Base'First + Natural'Min (Base'Length, 40) - 1)
        & "-" & Http_Client.Crypto.Digest_SHA256_Hex (Full) (1 .. 8);
   end Registration_Name;

   function XML (Value : String) return String is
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
                  raise Invalid_Registration;
               end if;
               Append (Result, C);
         end case;
      end loop;
      return To_String (Result);
   end XML;

   function Unit_Text (Value : String) return String is
   begin
      --  systemd expands % and $ and reads \ and " as syntax.
      if Value = "" or else (for some C of Value => C < ' ' or else C in ASCII.DEL | '"' | '\' | '$' | '%') then
         raise Invalid_Registration;
      end if;
      return Value;
   end Unit_Text;

   function Service (Item : Registration) return String is
     ("[Unit]" & LF
      & "Description=Backup job " & Unit_Text (To_String (Item.Job_File)) & LF
      & "[Service]" & LF
      & "Type=oneshot" & LF
      & "NoNewPrivileges=yes" & LF
      & "WorkingDirectory=" & Unit_Text (To_String (Item.Directory)) & LF
      & "ExecStart=""" & Unit_Text (To_String (Item.Program)) & """ --run-job """
      & Unit_Text (To_String (Item.Job_File)) & """" & LF);

   function Divides_Day (Hours : Positive) return Boolean is
     (Hours <= 24 and then 24 mod Hours = 0);

   function Timer_Definition (Item : Registration) return String is
      When_Due : constant Timing := Timing_Of (To_String (Item.Schedule));
   begin
      return "[Unit]" & LF
        & "Description=Schedule for backup job " & Unit_Text (To_String (Item.Job_File)) & LF
        & "[Timer]" & LF
        & (if When_Due.Daily then
              "OnCalendar=*-*-* " & Two_Digits (When_Due.Hour) & ":" & Two_Digits (When_Due.Minute) & ":00" & LF
              & "Persistent=true" & LF
           elsif Divides_Day (When_Due.Every) then
              --  Calendar times let systemd catch up on a run missed while off.
              "OnCalendar=*-*-* " & (if When_Due.Every = 24 then "00" else "00/" & Decimal (When_Due.Every))
              & ":00:00" & LF
              & "Persistent=true" & LF
           else
              "OnStartupSec=10min" & LF
              & "OnUnitActiveSec=" & Decimal (When_Due.Every) & "h" & LF)
        & "[Install]" & LF
        & "WantedBy=timers.target" & LF;
   end Timer_Definition;

   function Launch_Agent (Item : Registration) return String is
      When_Due : constant Timing := Timing_Of (To_String (Item.Schedule));

      function Text (Value : Unbounded_String) return String is
        ("<string>" & XML (To_String (Value)) & "</string>");
      --  One start time, or one for every Nth hour of the day.
      function Start_Times return String is
         Result : Unbounded_String;

         procedure Add (Hour, Minute : Natural) is
         begin
            Append (Result, "<dict><key>Hour</key><integer>" & Decimal (Hour)
                    & "</integer><key>Minute</key><integer>" & Decimal (Minute) & "</integer></dict>");
         end Add;
      begin
         if When_Due.Daily then
            Add (When_Due.Hour, When_Due.Minute);
            return To_String (Result);
         end if;
         for Run_Number in 0 .. 24 / When_Due.Every - 1 loop
            Add (Run_Number * When_Due.Every, 0);
         end loop;
         return "<array>" & To_String (Result) & "</array>";
      end Start_Times;
   begin
      return "<?xml version=""1.0"" encoding=""UTF-8""?>" & LF
        & "<plist version=""1.0""><dict><key>Label</key>" & Text (Item.Name) & LF
        & "<key>ProgramArguments</key><array>" & Text (Item.Program)
        & "<string>--run-job</string>" & Text (Item.Job_File) & "</array>" & LF
        & "<key>WorkingDirectory</key>" & Text (Item.Directory) & LF
        & (if When_Due.Daily or else Divides_Day (When_Due.Every) then
              "<key>StartCalendarInterval</key>" & Start_Times
           else
              --  launchd counts an interval from each login, so a long one might
              --  never pass. Run at login too.
              "<key>RunAtLoad</key><true/><key>StartInterval</key><integer>"
              & Decimal (When_Due.Every * 3_600) & "</integer>") & LF
        & "</dict></plist>" & LF;
   end Launch_Agent;

   function Scheduled_Task (Item : Registration) return String is
      When_Due : constant Timing := Timing_Of (To_String (Item.Schedule));
      User     : constant String := XML (To_String (Item.User));

      function Start (Clock : String) return String is
        ("<StartBoundary>2020-01-01T" & Clock & ":00</StartBoundary>");
   begin
      if (for some C of To_String (Item.Job_File) => C in '"' | '%') then
         raise Invalid_Registration;
      end if;
      return "<?xml version=""1.0"" encoding=""UTF-8""?>" & LF
        & "<Task version=""1.2"" xmlns=""http://schemas.microsoft.com/windows/2004/02/mit/task"">" & LF
        & "<Triggers>"
        & (if When_Due.Daily then
              "<CalendarTrigger>" & Start (Two_Digits (When_Due.Hour) & ":" & Two_Digits (When_Due.Minute))
              & "<ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay></CalendarTrigger>"
           else
              "<TimeTrigger><Repetition><Interval>PT" & Decimal (When_Due.Every) & "H</Interval></Repetition>"
              & Start ("00:00") & "</TimeTrigger>")
        & "</Triggers>" & LF
        & "<Principals><Principal id=""Owner""><UserId>" & User & "</UserId>"
        & "<LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>" & LF
        --  By default a task is skipped on battery power and ended after 3 days.
        & "<Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>"
        & "<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>"
        & "<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>"
        & "<StartWhenAvailable>true</StartWhenAvailable>"
        & "<ExecutionTimeLimit>PT0S</ExecutionTimeLimit></Settings>" & LF
        & "<Actions Context=""Owner""><Exec><Command>" & XML (To_String (Item.Program)) & "</Command>"
        & "<Arguments>--run-job &quot;" & XML (To_String (Item.Job_File)) & "&quot;</Arguments>"
        & "<WorkingDirectory>" & XML (To_String (Item.Directory)) & "</WorkingDirectory>"
        & "</Exec></Actions></Task>" & LF;
   end Scheduled_Task;

   function Definition
     (Platform : Hostkit.Host.Kind; Item : Registration) return String is
     (case Platform is
         when Host.MacOS => Launch_Agent (Item),
         when Host.Windows => Scheduled_Task (Item),
         when Host.Linux => Service (Item),
         when Host.Unsupported => raise Invalid_Registration);

   function Unit_Directory return String is
     (case Host.Current is
         when Host.Windows => Env.Value ("LOCALAPPDATA") & "/backup",
         when Host.MacOS => Env.Value ("HOME") & "/Library/LaunchAgents",
         when others => Env.Value ("XDG_CONFIG_HOME", Env.Value ("HOME") & "/.config") & "/systemd/user");

   function Unit_Path (Name : String) return String is
     (Unit_Directory & "/" & Name
      & (case Host.Current is
            when Host.Windows => ".xml",
            when Host.MacOS => ".plist",
            when others => ".service"));

   function Timer_Path (Name : String) return String is
     (Unit_Directory & "/" & Name & ".timer");

   function Call (Program : String; Args : Proc.Argument_Items) return Boolean is
     (Proc.Run_Status
        ("Backup job schedule", Ada.Directories.Current_Directory, Program, Proc.Arguments (Args), True) = 0);

   function Systemd (Verb, Unit : String) return Boolean is
     (Call ("/usr/bin/systemctl",
            (if Unit = "" then [Proc.Argument ("--user"), Proc.Argument (Verb)]
             else [Proc.Argument ("--user"), Proc.Argument (Verb), Proc.Argument (Unit)])));

   function Tasks (Args : Proc.Argument_Items) return Boolean is
     (Call (Env.Value ("SystemRoot") & "\System32\schtasks.exe", Args));

   function Launch_Domain return String is
      User : Natural;
   begin
      if not Hostkit.Process.Current_User_Id (User) then
         raise Invalid_Registration;
      end if;
      return "gui/" & Decimal (User);
   end Launch_Domain;

   function Launch (Verb, Target : String) return Boolean is
     (Call ("/bin/launchctl", [Proc.Argument (Verb), Proc.Argument (Target)]));

   procedure Delete_If_Exists (Path : String) is
   begin
      if not Hostkit.Fs.Entry_Is_Absent (Path) then
         Ada.Directories.Delete_File (Path);
      end if;
   end Delete_If_Exists;

   function Is_Installed (Name : String) return Boolean is
     (not Hostkit.Fs.Entry_Is_Absent (Unit_Path (Name)));

   function Remove (Name : String) return Boolean is
      Done : Boolean;
   begin
      case Host.Current is
         when Host.Linux =>
            Done := Systemd ("stop", Name & ".timer") and then Systemd ("disable", Name & ".timer");
            Delete_If_Exists (Timer_Path (Name));
            Delete_If_Exists (Unit_Path (Name));
            return Systemd ("daemon-reload", "") and then Done;
         when Host.MacOS =>
            Done := Launch ("bootout", Launch_Domain & "/" & Name);
            Delete_If_Exists (Unit_Path (Name));
            return Done;
         when Host.Windows =>
            Done := Tasks ([Proc.Argument ("/Delete"), Proc.Argument ("/F"), Proc.Argument ("/TN"),
                            Proc.Argument (Name)]);
            Delete_If_Exists (Unit_Path (Name));
            return Done;
         when Host.Unsupported =>
            return False;
      end case;
   end Remove;

   function Install (Item : Registration) return Boolean is
      Name : constant String := To_String (Item.Name);
      Text : constant String := Definition (Host.Current, Item);
   begin
      Ada.Directories.Create_Path (Unit_Directory);
      if Hostkit.Fs.Is_Link (Unit_Path (Name)) or else Hostkit.Fs.Is_Link (Timer_Path (Name)) then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "The schedule file must not be a link: " & Unit_Path (Name));
         return False;
      end if;
      case Host.Current is
         when Host.Linux =>
            Project_Tools.Files.Write_Text_File (Unit_Path (Name), Text);
            Project_Tools.Files.Write_Text_File (Timer_Path (Name), Timer_Definition (Item));
            --  Restart, so that a changed schedule replaces a running timer.
            return Systemd ("daemon-reload", "")
              and then Systemd ("enable", Name & ".timer")
              and then Systemd ("restart", Name & ".timer");
         when Host.MacOS =>
            if Is_Installed (Name) and then not Launch ("bootout", Launch_Domain & "/" & Name) then
               Ada.Text_IO.Put_Line ("The earlier schedule was not loaded.");
            end if;
            Project_Tools.Files.Write_Text_File (Unit_Path (Name), Text);
            return Call ("/bin/launchctl",
                         [Proc.Argument ("bootstrap"), Proc.Argument (Launch_Domain),
                          Proc.Argument (Unit_Path (Name))]);
         when Host.Windows =>
            Project_Tools.Files.Write_Text_File (Unit_Path (Name), Text);
            return Tasks ([Proc.Argument ("/Create"), Proc.Argument ("/F"), Proc.Argument ("/TN"),
                           Proc.Argument (Name), Proc.Argument ("/XML"), Proc.Argument (Unit_Path (Name))]);
         when Host.Unsupported =>
            return False;
      end case;
   end Install;

   function Status (Name : String) return Boolean is
     (case Host.Current is
         when Host.Linux => Systemd ("list-timers", Name & ".timer"),
         when Host.MacOS => Launch ("print", Launch_Domain & "/" & Name),
         when Host.Windows =>
            Tasks ([Proc.Argument ("/Query"), Proc.Argument ("/V"), Proc.Argument ("/FO"), Proc.Argument ("LIST"),
                    Proc.Argument ("/TN"), Proc.Argument (Name)]),
         when Host.Unsupported => False);

   procedure Warn (Text : String) is
   begin
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Text);
   end Warn;

   function Run
     (Command, Job_File : String;
      Complain          : not null access procedure (Text : String)) return Boolean
   is
      Name       : constant String := Registration_Name (Job_File);
      Job        : Backup.Jobs.Job_Configuration;
      Diagnostic : Unbounded_String;
      Item       : Registration;
   begin
      if Command in "status" | "remove" then
         --  The job file may be gone. Its path is enough.
         if not Is_Installed (Name) then
            Complain ("No schedule is installed for " & Job_File & ".");
            return False;
         elsif Command = "status" then
            return Status (Name);
         elsif Remove (Name) then
            Ada.Text_IO.Put_Line ("Removed the schedule for " & Job_File & ".");
            return True;
         end if;
         Complain ("The schedule files were deleted, but the system scheduler reported an error.");
         return False;
      elsif Command not in "preview" | "install" then
         Complain ("Use --job-schedule preview, install, status or remove with a job file.");
         return False;
      end if;

      if Backup.Jobs.Load (Job_File, Job, Diagnostic) /= Backup.Jobs.Job_Ok then
         Complain (To_String (Diagnostic));
         return False;
      elsif not Installable (To_String (Job.Schedule)) then
         Complain ("Set schedule=daily-at:HH:MM or schedule=interval-hours:N with N from 1 to"
                   & Integer'Image (Maximum_Interval) & " in the job file first.");
         return False;
      elsif Job.Password.Kind = Backup.Encryption.Password_Prompt then
         Complain ("A scheduled job cannot ask for a password. Use password_file in the job file.");
         return False;
      elsif Job.Password.Kind = Backup.Encryption.Password_Env then
         Warn ("Warning: the scheduler does not see variables set in this terminal. Use password_file, or set "
               & To_String (Job.Password.Value) & " for the scheduler.");
      end if;

      Item :=
        (Name      => To_Unbounded_String (Name),
         Program   => To_Unbounded_String (Host.Executable_Path),
         Job_File  => To_Unbounded_String (Ada.Directories.Full_Name (Job_File)),
         Directory => To_Unbounded_String (Ada.Directories.Current_Directory),
         User      => To_Unbounded_String
           (if Host.Current = Host.Windows then Env.Value ("USERDOMAIN") & "\" & Env.Value ("USERNAME") else ""),
         Schedule  => Job.Schedule);

      if Command = "preview" then
         Ada.Text_IO.Put_Line ("# " & Unit_Path (Name));
         Ada.Text_IO.Put (Definition (Host.Current, Item));
         if Host.Current = Host.Linux then
            Ada.Text_IO.Put_Line ("# " & Timer_Path (Name));
            Ada.Text_IO.Put (Timer_Definition (Item));
         end if;
         return True;
      elsif Install (Item) then
         Ada.Text_IO.Put_Line ("Scheduled " & Job_File & " (" & To_String (Job.Schedule) & ").");
         return True;
      end if;
      Complain ("The system scheduler did not accept the schedule. Its files are in " & Unit_Directory & ".");
      return False;
   exception
      when Invalid_Registration =>
         Complain ("The path of the job file, the program or the current folder holds a "
                   & "character that the scheduler would misread, such as %, $ or a quote.");
         return False;
      when others =>
         Complain ("The schedule could not be changed. Check the job file and access to " & Unit_Directory & ".");
         return False;
   end Run;
end Backup.Job_Schedules;
