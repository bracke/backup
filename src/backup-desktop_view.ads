with Ada.Strings.Unbounded;
with Backup.Desktop_Settings;
with Guikit.Row_Form;
with Hostkit;

--  What the window shows and what its controls do, apart from drawing it.
package Backup.Desktop_View is
   --  State is the sync state folder, Program the backup program.
   procedure Open (Program, State : String);

   --  The controls for a window that is Columns characters wide.
   function Rows (Columns : Positive) return Guikit.Row_Form.Row_Vectors.Vector;

   function Title return String;

   --  Carry out a change that the user made.
   procedure Apply (Change : Guikit.Row_Form.Change);

   --  Leave a question or a file list. False if there is none.
   function Go_Back return Boolean;

   --  Read the recorded result again.
   procedure Refresh;

   --  Take the results of finished commands. True if there is something new to
   --  show.
   function Update return Boolean;

   --  Whether a sync runs that the window must wait for.
   function Working return Boolean;

   --  Say that the window stays open until the run is finished.
   procedure Explain_Waiting;

   --  The parts of the controls' keys, for the tests.
   Pause_Key           : constant String := "pause";
   Resume_Key          : constant String := "resume";
   Refresh_Key         : constant String := "refresh";
   Save_Key            : constant String := "save";
   Preview_Key         : constant String := "preview";
   Sync_Key            : constant String := "sync";
   Service_Preview_Key : constant String := "service-preview";
   Service_Install_Key : constant String := "service-install";
   Confirm_Key         : constant String := "confirm";
   Cancel_Key          : constant String := "cancel";
   Choose_Folder_Key   : constant String := "choose-folder";
   Policy_Key          : constant String := "policy";
   Field_Prefix        : constant String := "field-";
   Option_Prefix       : constant String := "option-";
   Browse_Prefix       : constant String := "browse-";
   Entry_Prefix        : constant String := "entry-";

private
   --  For the window and the tests.
   package Settings renames Backup.Desktop_Settings;
   subtype UString is Ada.Strings.Unbounded.Unbounded_String;
   subtype Words is Hostkit.String_Vectors.Vector;
end Backup.Desktop_View;
