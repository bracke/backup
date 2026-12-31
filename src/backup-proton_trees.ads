with Ada.Strings.Unbounded;
with Proton_Drive.Accounts;

package Backup.Proton_Trees is
   package Native renames Proton_Drive.Accounts;
   use Ada.Strings.Unbounded;

   type Summary is record
      Uploaded, Downloaded, Unchanged, Conflicts, Folders : Natural := 0;
   end record;

   --  Each pass takes a fresh remote listing. No deletion is propagated.
   function Run
     (Session, Remote, Root, State : String; Two_Way, Preview : Boolean;
      Totals : out Summary; Diagnostic : out Unbounded_String;
      Transfer : not null access function
        (Session_Path, Remote_Path, Local : String; Action : Native.Drive_Action;
         Diagnostic : out Unbounded_String;
         Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
         Report : access Native.Transfer_Report := null; Source : Native.Archive_State := Native.No_Archive;
         Observe : access procedure (Name, Version : String) := null) return Proton_Drive.SDK_Status
         := Native.Stored_Transfer'Access) return Boolean;
end Backup.Proton_Trees;
