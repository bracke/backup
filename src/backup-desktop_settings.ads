with Ada.Strings.Unbounded;
with Hostkit;

--  The choices of the sync window: checked, kept in the state folder, and
--  turned into arguments for backup.
package Backup.Desktop_Settings is
   subtype UString is Ada.Strings.Unbounded.Unbounded_String;

   type Field is (Session, Local, Remote, Ignore);
   type Option is (Two_Way, Queue_Offline, Detect_Renames, Propagate_Deletes, Resume, Notify);
   type Conflict_Policy is (Report, Keep_Both, Prefer_Local, Prefer_Remote);

   type Field_Texts is array (Field) of UString;
   type Option_Set is array (Option) of Boolean;

   type Settings is record
      Texts   : Field_Texts;
      Options : Option_Set := [others => False];
      Policy  : Conflict_Policy := Report;
   end record;

   --  Raised with a message for the user.
   Invalid : exception;

   --  Why the choices cannot be used with the state folder State, or "".
   function Problem (Item : Settings; State : String) return String;

   --  The arguments of one sync run. Raises Invalid if there is a Problem.
   function Arguments (Item : Settings; State : String) return Hostkit.String_Vectors.Vector;

   --  The answers to the questions of backup --sync-service COMMAND --advanced.
   --  Raises Invalid if there is a Problem.
   function Service_Answers (Item : Settings; State : String) return String;

   --  Keep the choices in State. Raises Invalid if that fails.
   procedure Save (Item : Settings; State : String);

   --  The choices kept in State, or the defaults if there are none. Raises
   --  Invalid if they cannot be used.
   function Load (State : String) return Settings;

   --  Whether backup --sync-pause has paused the sync of State.
   function Paused (State : String) return Boolean;

   File_Name : constant String := "sync-desktop.json";
end Backup.Desktop_Settings;
