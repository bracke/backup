with Ada.Strings.Unbounded;

with Hostkit.Host;

--  Run a job file on the schedule it names, through the scheduler of the host:
--  a systemd user timer, a macOS launch agent or a Windows scheduled task.
package Backup.Job_Schedules is

   --  What to register for one job file.
   type Registration is record
      --  Identifies the job. It depends only on the path of the job file.
      Name     : Ada.Strings.Unbounded.Unbounded_String;
      Program  : Ada.Strings.Unbounded.Unbounded_String;
      Job_File : Ada.Strings.Unbounded.Unbounded_String;
      --  Relative paths in the job file start here.
      Directory : Ada.Strings.Unbounded.Unbounded_String;
      --  Windows account that owns the task, as DOMAIN\NAME.
      User     : Ada.Strings.Unbounded.Unbounded_String;
      Schedule : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  Longest interval-hours value. Windows repeats a task for at most 31 days.
   Maximum_Interval : constant := 744;

   --  Raised when a value has no safe form in the scheduler's file.
   Invalid_Registration : exception;

   function Installable (Schedule : String) return Boolean;
   --  True for daily-at:HH:MM and for interval-hours:N up to Maximum_Interval.

   function Registration_Name (Job_File : String) return String;
   --  The file name without its extension, and a digest of the full path.

   function Definition
     (Platform : Hostkit.Host.Kind; Item : Registration) return String;
   --  The launch agent, the scheduled task, or the systemd service.

   function Timer_Definition (Item : Registration) return String;
   --  The systemd timer that starts the service.

   function Run
     (Command, Job_File : String;
      Complain          : not null access procedure (Text : String)) return Boolean;
   --  Carry out preview, install, status or remove, and report on the terminal.

end Backup.Job_Schedules;
