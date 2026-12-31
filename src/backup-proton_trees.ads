with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Directories;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Proton_Drive.Accounts;

package Backup.Proton_Trees is
   package Native renames Proton_Drive.Accounts;
   use Ada.Strings.Unbounded;

   type Watch_Cache is limited private;

   type Resolution is (Report_Conflict, Prefer_Local, Prefer_Remote, Keep_Both, Ask);
   type Options is record
      Resolve : Resolution := Report_Conflict;
      Skip_Special, Propagate_Deletes, Detect_Renames : Boolean := False;
      Queue_Offline, Notify, Resume : Boolean := False;
      Ignore_File : Unbounded_String;
      Watch_Seconds : Natural := 0;
   end record;

   function Pause (State : String; Enabled : Boolean) return Boolean;
   function Is_Paused (State : String) return Boolean;
   function Last_Status (State : String) return String;

   type Summary is record
      Deferred : Boolean := False;
      Reused_Directories, Reused_Digests : Natural := 0;
      Uploaded, Downloaded, Unchanged, Conflicts, Folders, Removed, Renamed : Natural := 0;
   end record;

   --  A validated event cursor permits incremental scans. Deletions are opt-in.
   function Run
     (Session, Remote, Root, State : String; Two_Way, Preview : Boolean;
      Totals : out Summary; Diagnostic : out Unbounded_String;
      Transfer : not null access function
        (Session_Path, Remote_Path, Local : String; Action : Native.Drive_Action;
         Diagnostic : out Unbounded_String;
         Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
         Report : access Native.Transfer_Report := null; Source : Native.Archive_State := Native.No_Archive;
         Observe : access procedure (Name, Version : String) := null;
         Progress : access procedure (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural) := null;
         Tree : access Native.Tree_Identity := null)
         return Proton_Drive.SDK_Status
         := Native.Stored_Transfer'Access;
      Policy : Options := (others => <>);
      Snapshot : access Watch_Cache := null) return Boolean;
private
   type Observation is record
      Name, Version : Unbounded_String;
   end record;
   package Observations is new Ada.Containers.Vectors (Positive, Observation);
   package Names is new Ada.Containers.Vectors (Positive, Unbounded_String);
   type Local_Entry is record
      Stamp, Digest : Unbounded_String;
      Children : Names.Vector;
   end record;
   package Local_Index is new Ada.Containers.Indefinite_Ordered_Maps (String, Local_Entry);
   package Scopes is new Ada.Containers.Indefinite_Ordered_Sets (String);
   type Watch_Cache is limited record
      Uploaded_Parents : Scopes.Set;
      Local : Local_Index.Map;
      Rules_ID : Unbounded_String;
      Tree, Cursor, Volume : Unbounded_String;
      Listing : Observations.Vector;
      Reused : Natural := 0;
   end record;
end Backup.Proton_Trees;
