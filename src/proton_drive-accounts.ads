with CryptoLib.Random;
with Ada.Directories;
with Http_Client.Headers;
private with Hostkit.Metadata;

--  First-party Core authentication, isolated from the descriptor transport.
--  A successful bootstrap establishes access to My Files, not permission to
--  send provider-specific wire formats to Drive.
package Proton_Drive.Accounts is
   type Endpoint is
     (Challenge, Authenticate, Two_Factor, Rotate, My_Files, User_Keys, Key_Salts, Address_Keys,
      Children, Links, Revision, Storage, Sign_Out, Draft, Folder_Create, Verification,
      Reserve_Block, Send_Block, Commit, Trash_Link, Revision_Draft, Rename_Link, Move_Link, Restore_Link);
   --  The native transport supplies a fresh request and a delay hook.
   --  Only read operations with explicit transient HTTP responses can retry.
   function Execute_With_Retry
     (Operation : Endpoint;
      Attempt : not null access function
        (Code : out Natural; Fields : out Http_Client.Headers.Header_List) return SDK_Status;
      Wait : not null access procedure (Seconds : Duration)) return SDK_Status;

   type Drive_Action is
     (Read_Only, Verify_File, Upload, Upload_With_Parents, New_Revision, Sync_File, Sync_With_Parents,
      Make_Folder, Make_Path, Trash_File, Inspect_Trash, Resume_Pinned, Inspect_Restore,
      Recover_Upload, Inspect_Upload, Move_File, Restore_Trash);
   type Account is private;

   --  Capture the local archive before ZIP verification and keep this
   --  identity through authentication, remote comparison and commit.
   type Archive_State is private;
   No_Archive : constant Archive_State;
   function Inspect_Archive (Path : String) return Archive_State;
   type Sync_Plan is (Unchanged, Create_File, Create_Path_And_File, Add_Revision);

   type Transfer_Outcome is
     (No_Transfer, Content_Matched, Downloaded, File_Created, Revision_Added, Commit_Confirmed, Restore_Inspected,
      Draft_Inspected, Commit_Inspected, Trash_Inspected);
   type Transfer_Report is record
      Outcome : Transfer_Outcome := No_Transfer;
      Link_ID, Revision_ID : Ada.Strings.Unbounded.Unbounded_String;
      From_Checkpoint : Boolean := False;
      Reused_Blocks, Downloaded_Blocks, Uploaded_Blocks, Missing_Blocks : Natural := 0;
      Retained_Cache_Files : Natural := 0;
      Preserved_Part, Checkpoint_Retained : Boolean := False;
   end record;

   type Revision_Info is record
      ID : Ada.Strings.Unbounded.Unbounded_String;
      Active : Boolean;
      Created, Size : Long_Long_Integer;  --  Unix seconds (-1 if unavailable), server-reported bytes
   end record;
   function Valid_Revision_ID (Value : String) return Boolean;

   --  Returns zero for sizes outside the native writer's supported range.
   function Upload_Block_Size (Size : Ada.Directories.File_Size) return Natural;

   --  Validate every component before creating folders or building a ZIP.
   function Valid_Creation_Path (Path : String) return Boolean;

   subtype Byte_Count is Long_Long_Integer range 0 .. Long_Long_Integer'Last;
   type Quota_Info is record
      Split : Boolean := False;
      Used, Limit : Byte_Count := 0;
   end record;
   function Available (Space : Quota_Info) return Long_Long_Integer;
   function Fits (Space : Quota_Info; Size : Ada.Directories.File_Size) return Boolean;
   function Check_Quota
     (Item : in out Account; Space : out Quota_Info;
      Diagnostic : out Ada.Strings.Unbounded.Unbounded_String;
      On_Refresh : access procedure (Updated : in out Account) := null) return SDK_Status;

   function Login
     (Username : String;
      Read_Secret : not null access function (Label : String) return String;
      Item : out Account;
      Diagnostic : out Ada.Strings.Unbounded.Unbounded_String) return SDK_Status;

   --  With Visit, Remote_Path selects a folder relative to My Files.
   --  Recursive visits include paths relative to the selected folder.
   --  Uploads and restores lock the local path and require Resume when
   --  a checkpoint exists. Read-only sync previews do not acquire a lock.
   --  For sync, revision uploads and Trash, Revision_ID guards the active revision.
   --  Require_Missing prevents sync from revising an existing file.
   --  Preview_Base receives its ID or an empty string for a missing file.
   --  Resume_Pinned and Inspect_Restore require an existing restore checkpoint.
   --  Inspect_Restore reports cache coverage without fetching storage blocks.
   --  Recover_Upload and Inspect_Upload require an existing upload checkpoint.
   --  Inspect_Upload verifies previously accepted blocks without sending data.
   --  Sync previews and errors clear Report.
   --  On_Refresh runs after validated token rotation, before request replay.
   --  It may persist the updated account with Save.
   --  Passing Preview requests a read-only sync plan, valid only on SDK_Ok.
   function Check_Drive
     (Item : in out Account;
      Diagnostic : out Ada.Strings.Unbounded.Unbounded_String;
      Mailbox_Password : String := "";
      Visit : access procedure (Name : String; Folder : Boolean) := null;
      Remote_Path, Destination : String := "";
      Resume : Boolean := False;
      Action : Drive_Action := Read_Only; Recursive : Boolean := False;
      Revision_ID : String := ""; On_Revision : access procedure (Info : Revision_Info) := null;
      Preview : access Sync_Plan := null;
      Preview_Base : access Ada.Strings.Unbounded.Unbounded_String := null;
      Require_Missing : Boolean := False;
      Report : access Transfer_Report := null;
      On_Refresh : access procedure (Updated : in out Account) := null;
      Source : Archive_State := No_Archive;
      Observe : access procedure (Name, Version : String) := null) return SDK_Status;

   type Credential_Kind is (Session_Key, Mailbox);
   Credential_Error : exception;
   function Configured (Kind : Credential_Kind) return Boolean;
   function Credential (Kind : Credential_Kind) return String;

   function Stored_Transfer
     (Session_Path, Remote_Path, Local : String; Action : Drive_Action;
      Diagnostic : out Ada.Strings.Unbounded.Unbounded_String;
      Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
      Report : access Transfer_Report := null; Source : Archive_State := No_Archive;
      Observe : access procedure (Name, Version : String) := null) return SDK_Status;

   --  Revoke only the saved session and remove its file after confirmation.
   function Logout_File
     (Path, Passphrase : String; Diagnostic : out Ada.Strings.Unbounded.Unbounded_String) return SDK_Status;
   function Logout (Item : in out Account) return Boolean;

   function Refreshed (Item : Account) return Boolean;
   function Save
     (Path, Passphrase : String;
      Item : in out Account;
      Diagnostic : out Ada.Strings.Unbounded.Unbounded_String;
      Replacing : Boolean := False) return Boolean;
   function Load
     (Path, Passphrase : String;
      Item : out Account;
      Diagnostic : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;

   --  The protocol accepts a transport so offline tests can replay published
   --  proofs. The production client fixes both origin and paths in code.
   generic
      with function Exchange
        (Operation : Endpoint;
         Session : Session_Info;
         Payload : String;
         Response : out Ada.Strings.Unbounded.Unbounded_String;
         Diagnostic : out Ada.Strings.Unbounded.Unbounded_String;
         Resource : String := "") return SDK_Status;
      Concurrent_Storage : Boolean := False;
   package Protocol is
      function Start
        (Username : String;
         Read_Secret : not null access function (Label : String) return String;
         Random : in out CryptoLib.Random.Random_Source;
         Item : out Account;
         Diagnostic : out Ada.Strings.Unbounded.Unbounded_String) return SDK_Status;
      function Revoke
        (Item : in out Account; Diagnostic : out Ada.Strings.Unbounded.Unbounded_String) return SDK_Status;
      function Logout_File
        (Path, Passphrase : String; Diagnostic : out Ada.Strings.Unbounded.Unbounded_String) return SDK_Status;
      function Check_Quota
        (Item : in out Account; Space : out Quota_Info;
         Diagnostic : out Ada.Strings.Unbounded.Unbounded_String;
         On_Refresh : access procedure (Updated : in out Account) := null) return SDK_Status;
      function Bootstrap
        (Item : in out Account;
         Diagnostic : out Ada.Strings.Unbounded.Unbounded_String;
         Mailbox_Password : String := "";
         Visit : access procedure (Name : String; Folder : Boolean) := null;
         Remote_Path, Destination : String := "";
         Resume : Boolean := False;
         Action : Drive_Action := Read_Only; Recursive : Boolean := False;
         Revision_ID : String := ""; On_Revision : access procedure (Info : Revision_Info) := null;
         Preview : access Sync_Plan := null;
         Preview_Base : access Ada.Strings.Unbounded.Unbounded_String := null;
         Require_Missing : Boolean := False;
         Report : access Transfer_Report := null;
         On_Refresh : access procedure (Updated : in out Account) := null;
         Source : Archive_State := No_Archive;
         Observe : access procedure (Name, Version : String) := null) return SDK_Status;
      function Stored_Transfer
        (Session_Path, Remote_Path, Local : String; Action : Drive_Action;
         Diagnostic : out Ada.Strings.Unbounded.Unbounded_String;
         Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
         Report : access Transfer_Report := null; Source : Archive_State := No_Archive;
         Observe : access procedure (Name, Version : String) := null) return SDK_Status;
   end Protocol;
private
   type Archive_State is record
      Identity : Hostkit.Metadata.Entry_Identity;
      Revision : Hostkit.Metadata.Entry_Revision;
   end record;
   No_Archive : constant Archive_State := (others => <>);
   Max_Manifest_Entries : constant := 65_536;
   type Account is record
      Rotated : Boolean := False;
      File_Digest : Ada.Strings.Unbounded.Unbounded_String;
      Session : Session_Info;
      User_Id : Ada.Strings.Unbounded.Unbounded_String;
      Volume_Id : Ada.Strings.Unbounded.Unbounded_String;
      Share_Id : Ada.Strings.Unbounded.Unbounded_String;
      Root_Id : Ada.Strings.Unbounded.Unbounded_String;
   end record;
end Proton_Drive.Accounts;
