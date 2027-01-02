with Backup_Test_Temp;
with Ada.Calendar;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Interfaces;

with GNAT.OS_Lib;

with Hostkit.Fs;
with Hostkit.Metadata;

with Backup.CLI;
with Backup.Deltas;
with Backup.Encryption;
with Backup.Incremental;
with Backup.Manifest;
with Backup.Paths;
with Backup.Private_Files;
with Backup.Scanner;
with Backup.Workflow;
with Backup.Zip;

procedure Backup_Incremental_Tests is
   use Ada.Strings.Unbounded;
   use type Ada.Directories.File_Size;
   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;
   use type Backup.Deltas.Read_Status;
   use type Backup.Encryption.Envelope_Status;
   use type Backup.Paths.Validation_Status;
   use type GNAT.OS_Lib.OS_Time;
   use type Backup.Workflow.Execution_Status;

   use type Backup.Incremental.Plan_Status;
   use type Backup.Incremental.Decision_Kind;
   use type Backup.Zip.Write_Result;
   use type Backup.Manifest.Build_Result;

   Failures : Natural := 0;

   procedure Check
     (Condition : Boolean;
      Name      : String)
   is
   begin
      if not Condition then
         Failures := Failures + 1;
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "FAIL: " & Name);
      end if;
   end Check;

   function Root return String is
   begin
      return Ada.Directories.Compose
        (Backup_Test_Temp.Base,
         "backup_incremental_tests");
   end Root;

   procedure Ensure_Clean_Root is
   begin
      if Ada.Directories.Exists (Root) then
         Ada.Directories.Delete_Tree (Root);
      end if;
      Ada.Directories.Create_Path (Root);
   end Ensure_Clean_Root;

   procedure Write_Text
     (Path : String;
      Text : String)
   is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Ada.Streams.Stream_IO.Create
        (File, Ada.Streams.Stream_IO.Out_File, Path);
      if Text'Length > 0 then
         declare
            Data : Ada.Streams.Stream_Element_Array
              (1 .. Ada.Streams.Stream_Element_Offset (Text'Length));
            Pos  : Ada.Streams.Stream_Element_Offset := Data'First;
         begin
            for Ch of Text loop
               Data (Pos) := Ada.Streams.Stream_Element (Character'Pos (Ch));
               Pos := Pos + Ada.Streams.Stream_Element_Offset (1);
            end loop;
            Ada.Streams.Stream_IO.Write (File, Data);
         end;
      end if;
      Ada.Streams.Stream_IO.Close (File);
   end Write_Text;

   function Archive_Path (Name : String) return Backup.Paths.Archive_Path is
      Result : Backup.Paths.Archive_Path;
      Status : constant Backup.Paths.Validation_Status :=
        Backup.Paths.Make_Archive_Path (Name, Result);
   begin
      pragma Assert (Status = Backup.Paths.Valid, "test archive path valid");
      return Result;
   end Archive_Path;

   function Scan_File
     (Source_Path  : String;
      Archive_Name : String;
      Method       : Backup.Zip.Compression_Method)
      return Backup.Scanner.Discovered_Entry
   is
   begin
      return
        (Source_Path           =>
           Backup.Paths.Normalize_File_System_Path (Source_Path),
         Archive_Path          => Archive_Path (Archive_Name),
         Kind                  => Backup.Scanner.Entry_File,
         Byte_Size             =>
           Unsigned_64 (Ada.Directories.Size (Source_Path)),
         Has_Modification_Time => False,
         Modification_Time     => Ada.Calendar.Time_Of (1901, 1, 1),
         Compression_Method    => Method,
         Has_Prepared_Payload  => False,
         Prepared_Payload_Path => Ada.Strings.Unbounded.Null_Unbounded_String,
         Prepared_Compressed_Size => 0,
         Link_Target           => Null_Unbounded_String,
         Hard_Link             => Null_Unbounded_String);
   end Scan_File;

   function Scan_Symlink
     (Archive_Name : String;
      Target       : String)
      return Backup.Scanner.Discovered_Entry
   is
   begin
      return
        (Source_Path           =>
           Backup.Paths.Normalize_File_System_Path ("."),
         Archive_Path          => Archive_Path (Archive_Name),
         Kind                  => Backup.Scanner.Entry_Symlink,
         Byte_Size             => Unsigned_64 (Target'Length),
         Has_Modification_Time => False,
         Modification_Time     => Ada.Calendar.Time_Of (1901, 1, 1),
         Compression_Method    => Backup.Zip.Stored,
         Has_Prepared_Payload  => False,
         Prepared_Payload_Path => Ada.Strings.Unbounded.Null_Unbounded_String,
         Prepared_Compressed_Size => 0,
         Link_Target           => To_Unbounded_String (Target),
         Hard_Link             => Null_Unbounded_String);
   end Scan_Symlink;

   function Zip_File
     (Source_Path  : String;
      Archive_Name : String;
      Method       : Backup.Zip.Compression_Method)
      return Backup.Zip.Source_Entry
   is
   begin
      return
        (Source_Path  => Backup.Paths.Normalize_File_System_Path (Source_Path),
         Archive_Path => Archive_Path (Archive_Name),
         Byte_Size    => 0,
         Method       => Method,
         Kind         => Backup.Zip.Source_File,
         Generated    => False,
         Has_Prepared_Payload  => False,
         Prepared_Payload_Path => Ada.Strings.Unbounded.Null_Unbounded_String,
         Prepared_Compressed_Size => 0,
         Content      => Null_Unbounded_String,
         Hard_Link    => Null_Unbounded_String);
   end Zip_File;

   function Find_Decision
     (Plan : Backup.Incremental.Plan;
      Name : String)
      return Backup.Incremental.Decision_Kind
   is
   begin
      for Item of Plan.Items loop
         if To_String (Item.Archive_Path) = Name then
            return Item.Decision;
         end if;
      end loop;
      return Backup.Incremental.Decision_Skipped;
   end Find_Decision;

   function Contains
     (Text     : Unbounded_String;
      Fragment : String)
      return Boolean
   is
   begin
      return Ada.Strings.Unbounded.Index (Text, Fragment) /= 0;
   end Contains;

   procedure Test_Archive_Planning is
      Old_A      : constant String :=
        Ada.Directories.Compose (Root, "old-a.txt");
      Old_B      : constant String :=
        Ada.Directories.Compose (Root, "old-b.txt");
      Old_D      : constant String :=
        Ada.Directories.Compose (Root, "old-d.txt");
      Removed    : constant String :=
        Ada.Directories.Compose (Root, "removed.txt");
      Current_A  : constant String :=
        Ada.Directories.Compose (Root, "current-a.txt");
      Current_B  : constant String :=
        Ada.Directories.Compose (Root, "current-b.txt");
      Current_C  : constant String :=
        Ada.Directories.Compose (Root, "current-c.txt");
      Current_D  : constant String :=
        Ada.Directories.Compose (Root, "current-d.txt");
      Archive    : constant String :=
        Ada.Directories.Compose (Root, "previous.zip");
      Prior_Zip  : Backup.Zip.Source_Entry_Vectors.Vector;
      Current    : Backup.Scanner.Entry_Vectors.Vector;
      Plan       : Backup.Incremental.Plan;
      Diagnostic : Unbounded_String;
      Status     : Backup.Incremental.Plan_Status;
   begin
      Write_Text (Old_A, "same");
      Write_Text (Old_B, "before");
      Write_Text (Old_D, "same deflated");
      Write_Text (Removed, "gone");
      Prior_Zip.Append (Zip_File (Old_A, "a.txt", Backup.Zip.Stored));
      Prior_Zip.Append (Zip_File (Old_B, "b.txt", Backup.Zip.Deflated));
      Prior_Zip.Append (Zip_File (Old_D, "d.txt", Backup.Zip.Deflated));
      Prior_Zip.Append (Zip_File (Removed, "removed.txt", Backup.Zip.Stored));
      Check
        (Backup.Zip.Create_Archive (Archive, Prior_Zip) = Backup.Zip.Write_Ok,
         "previous archive created");

      Write_Text (Current_A, "same");
      Write_Text (Current_B, "after");
      Write_Text (Current_C, "new");
      Write_Text (Current_D, "same deflated");
      Current.Append (Scan_File (Current_A, "a.txt", Backup.Zip.Stored));
      Current.Append (Scan_File (Current_B, "b.txt", Backup.Zip.Deflated));
      Current.Append (Scan_File (Current_C, "c.txt", Backup.Zip.Stored));
      Current.Append (Scan_File (Current_D, "d.txt", Backup.Zip.Deflated));

      Status := Backup.Incremental.Build_From_Archive
        (Archive, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Ok,
         "archive incremental planning succeeds: " & To_String (Diagnostic));
      Check
        (Find_Decision (Plan, "a.txt") = Backup.Incremental.Decision_Reused,
         "unchanged stored file reused");
      Check
        (Find_Decision (Plan, "b.txt") = Backup.Incremental.Decision_Modified,
         "changed deflated file modified");
      Check
        (Find_Decision (Plan, "c.txt") = Backup.Incremental.Decision_Added,
         "new file added");
      Check
        (Find_Decision (Plan, "d.txt") = Backup.Incremental.Decision_Reused,
         "unchanged deflated file reused");
      Check
        (Find_Decision (Plan, "removed.txt") =
         Backup.Incremental.Decision_Removed,
         "missing previous file removed");
      Check (Plan.Reused_Count = 2, "reused count");
      Check (Plan.Modified_Count = 1, "modified count");
      Check (Plan.Added_Count = 1, "added count");
      Check (Plan.Removed_Count = 1, "removed count");
      Backup.Incremental.Build_JSON_Report (Plan, Diagnostic);
      Check
        (Contains (Diagnostic, '"' & "format" & '"' & ": " &
           '"' & "backup-incremental-plan-v1" & '"'),
         "incremental JSON format marker");
      Check
        (Contains (Diagnostic, '"' & "decision" & '"' & ": " &
           '"' & "reused" & '"'),
         "incremental JSON includes reused decision");
      Backup.Incremental.Build_Dry_Run_Report (Plan, Diagnostic);
      Check
        (Contains (Diagnostic, "strategy: synthetic-full-archive"),
         "incremental dry-run strategy");
      Check
        (Contains (Diagnostic, "payload-reuse: semantic-plan"),
         "incremental dry-run states payload reuse strategy");
      Check
        (Contains (Diagnostic, "trust-model:"),
         "incremental dry-run states trust model");
   end Test_Archive_Planning;

   procedure Test_Manifest_And_Symlink_Planning is
      Current_File : constant String :=
        Ada.Directories.Compose (Root, "same.txt");
      Prior        : Backup.Scanner.Entry_Vectors.Vector;
      Current      : Backup.Scanner.Entry_Vectors.Vector;
      Manifest     : Unbounded_String;
      Manifest_Path : constant String :=
        Ada.Directories.Compose (Root, "manifest.json");
      Plan         : Backup.Incremental.Plan;
      Diagnostic   : Unbounded_String;
      Status       : Backup.Incremental.Plan_Status;
   begin
      Write_Text (Current_File, "same");
      Prior.Append (Scan_File (Current_File, "same.txt", Backup.Zip.Stored));
      Prior.Append (Scan_Symlink ("link", "target-one"));
      Prior.Append (Scan_Symlink ("quoted-link", "target""quoted"));
      Prior.Append
        (Scan_Symlink
           ("tricky-link",
            "note ""archive_path"": ""ghost.txt"""));
      Check
        (Backup.Manifest.Build (Prior, Manifest) = Backup.Manifest.Build_Ok,
         "prior manifest built");
      declare
         Text : constant String := To_String (Manifest);
      begin
         if Text'Length > 0 and then Text (Text'Last) = ASCII.LF then
            Write_Text (Manifest_Path, Text (Text'First .. Text'Last - 1));
         else
            Write_Text (Manifest_Path, Text);
         end if;
      end;

      Current.Append (Scan_File (Current_File, "same.txt", Backup.Zip.Stored));
      Current.Append (Scan_Symlink ("link", "target-two"));
      Current.Append (Scan_Symlink ("quoted-link", "target""quoted"));
      Current.Append
        (Scan_Symlink
           ("tricky-link",
            "note ""archive_path"": ""ghost.txt"""));
      Status := Backup.Incremental.Build_From_Manifest
        (Manifest_Path, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Ok,
         "manifest incremental planning succeeds: " & To_String (Diagnostic));
      Check
        (Find_Decision (Plan, "same.txt") =
         Backup.Incremental.Decision_Reused,
         "manifest unchanged file reused");
      Check
        (Find_Decision (Plan, "link") =
         Backup.Incremental.Decision_Modified,
         "manifest changed symlink modified");
      Check
        (Find_Decision (Plan, "quoted-link") =
         Backup.Incremental.Decision_Reused,
         "manifest escaped symlink target reused");
      Check
        (Find_Decision (Plan, "tricky-link") =
         Backup.Incremental.Decision_Reused,
         "manifest escaped key-like symlink target reused");
      Check
        (Natural (Plan.Items.Length) = 4,
         "escaped key-like symlink target does not create phantom entries");
   end Test_Manifest_And_Symlink_Planning;

   procedure Test_Rejection_Paths is
      Current_File : constant String :=
        Ada.Directories.Compose (Root, "reject-current.txt");
      Bad_Manifest : constant String :=
        Ada.Directories.Compose (Root, "bad-manifest.json");
      Out_File     : Ada.Text_IO.File_Type;
      Current      : Backup.Scanner.Entry_Vectors.Vector;
      Plan         : Backup.Incremental.Plan;
      Diagnostic   : Unbounded_String;
      Status       : Backup.Incremental.Plan_Status;
   begin
      Write_Text (Current_File, "same");
      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"" " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest root fields without comma are rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""bad-separator.txt"" " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest entry fields without comma are rejected");

      Current.Append (Scan_File (Current_File, "same.txt", Backup.Zip.Stored));
      Current.Append (Scan_File (Current_File, "same.txt", Backup.Zip.Stored));
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest & ".missing", Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Previous_Open_Failed,
         "missing manifest rejected as open failure");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""same.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}," &
         "{""archive_path"": ""same.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Current.Clear;
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Duplicate_Archive_Path,
         "duplicate prior manifest path rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""../evil"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Archive_Path,
         "invalid prior manifest path rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""note"": ""{"", " &
         """archive_path"": ""brace.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Ok,
         "manifest parser ignores braces inside string fields: " &
         To_String (Diagnostic));
      Check
        (Find_Decision (Plan, "brace.txt") =
         Backup.Incremental.Decision_Removed,
         "manifest parser found entry after string brace");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""link"", " &
         """kind"": ""symlink"", " &
         """compression_method"": ""stored"", " &
         """link_target"": ""x"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 1, " &
         """compressed_size"": 1}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Conflicting_Metadata,
         "conflicting prior symlink metadata rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""bad-link-size"", " &
         """kind"": ""symlink"", " &
         """compression_method"": ""stored"", " &
         """link_target"": ""x"", " &
         """crc32"": 2363233923, " &
         """uncompressed_size"": 2, " &
         """compressed_size"": 2}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Conflicting_Metadata,
         "prior symlink target length mismatch rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""file-with-link-target.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """link_target"": ""not-valid-for-file"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "prior file manifest entry with link_target rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""dup-link-target"", " &
         """kind"": ""symlink"", " &
         """compression_method"": ""stored"", " &
         """link_target"": ""x"", " &
         """link_target"": ""y"", " &
         """crc32"": 2363233923, " &
         """uncompressed_size"": 1, " &
         """compressed_size"": 1}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate symlink link_target is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "[]");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest with non-object root is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": []} " &
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest with trailing root content is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """format"": ""backup-manifest-v1"", " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate top-level manifest format is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [], ""entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate top-level manifest entries are rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""one.txt"", " &
         """archive_path"": ""two.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate manifest entry archive_path is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""dup-kind.txt"", " &
         """kind"": ""file"", " &
         """kind"": ""symlink"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate manifest entry required metadata is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"" " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest root fields without comma are rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""bad-separator.txt"" " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest entry fields without comma are rejected");

      Current.Append (Scan_File (Current_File, "same.txt", Backup.Zip.Stored));
      Current.Append (Scan_File (Current_File, "same.txt", Backup.Zip.Stored));
      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """archive_path"": ""outside-entries.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0, " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Current.Clear;
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Ok,
         "manifest planning ignores archive_path outside entries array: " &
         To_String (Diagnostic));
      Check
        (Natural (Plan.Items.Length) = 0,
         "archive_path outside entries array does not create prior entry");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1""}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest without entries array rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """metadata"": {""entries"": [" &
         "{""archive_path"": ""nested-only.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}, " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Current.Clear;
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Ok,
         "nested metadata entries are not used for incremental planning: " &
         To_String (Diagnostic));
      Check
        (Natural (Plan.Items.Length) = 0,
         "nested metadata entries do not create prior entries");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""metadata"": {""format"": ""backup-manifest-v1""}, " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "nested-only manifest format is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [42]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "non-object manifest entry is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [42, " &
         "{""archive_path"": ""after-scalar.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "non-object manifest entry before valid object is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""trailing-comma.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0},]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest entries trailing comma is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""bad-string.txt"" false, " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Current.Clear;
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest entry string with invalid trailing token is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""bad-number.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0x0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest entry number with invalid trailing token is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""leading-zero.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 00, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest entry number with leading zero is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """format"": ""backup-manifest-v1"", " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate top-level manifest format is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [], ""entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate top-level manifest entries are rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""one.txt"", " &
         """archive_path"": ""two.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate manifest entry archive_path is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""dup-kind.txt"", " &
         """kind"": ""file"", " &
         """kind"": ""symlink"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "duplicate manifest entry required metadata is rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"" " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest root fields without comma are rejected");

      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""bad-separator.txt"" " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Invalid_Manifest,
         "manifest entry fields without comma are rejected");

      Current.Append (Scan_File (Current_File, "same.txt", Backup.Zip.Stored));
      Current.Append (Scan_File (Current_File, "same.txt", Backup.Zip.Stored));
      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Bad_Manifest);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);
      Status := Backup.Incremental.Build_From_Manifest
        (Bad_Manifest, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Duplicate_Archive_Path,
         "duplicate current archive path rejected");
   end Test_Rejection_Paths;

   procedure Test_Skipped_Report_Planning is
      Manifest_Path : constant String :=
        Ada.Directories.Compose (Root, "empty-manifest.json");
      Out_File      : Ada.Text_IO.File_Type;
      Current       : Backup.Scanner.Entry_Vectors.Vector;
      Scan_Report   : Backup.Scanner.Scan_Report;
      Plan          : Backup.Incremental.Plan;
      Diagnostic    : Unbounded_String;
      Status        : Backup.Incremental.Plan_Status;
   begin
      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Manifest_Path);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": []}");
      Ada.Text_IO.Close (Out_File);

      Status := Backup.Incremental.Build_From_Manifest
        (Manifest_Path, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Ok,
         "empty manifest incremental planning succeeds");

      Scan_Report.Ignored_Diagnostics.Append
        (Backup.Scanner.Ignored_Diagnostic'(Archive_Path             => To_Unbounded_String ("ignored-dir"),
          Kind                     => Backup.Scanner.Ignored_Directory,
          Matching_Ignore_File     => To_Unbounded_String (".gitignore"),
          Matching_Line_Number     => 1,
          Matching_Original_Text   => To_Unbounded_String ("ignored-dir/"),
          Pruned_Descendants       => True,
          Descendants_Unreachable  => True));
      Scan_Report.Symlink_Diagnostics.Append
        (Backup.Scanner.Symlink_Diagnostic'(Archive_Path => To_Unbounded_String ("skipped-link"),
          Source_Path  => To_Unbounded_String ("link"),
          Target_Text  => To_Unbounded_String ("target"),
          Action       => Backup.Scanner.Symlink_Skipped));

      Backup.Incremental.Append_Skipped_From_Report (Plan, Scan_Report);
      Check (Plan.Skipped_Count = 2, "skipped diagnostics counted");
      Check
        (Find_Decision (Plan, "ignored-dir") =
         Backup.Incremental.Decision_Skipped,
         "ignored directory represented as skipped");
      Check
        (Find_Decision (Plan, "skipped-link") =
         Backup.Incremental.Decision_Skipped,
         "skipped symlink represented as skipped");
      Backup.Incremental.Build_JSON_Report (Plan, Diagnostic);
      Check
        (Contains (Diagnostic, '"' & "decision" & '"' & ": " &
           '"' & "skipped" & '"'),
         "incremental JSON includes skipped decision");
      Check
        (Contains (Diagnostic, '"' & "kind" & '"' & ": " &
           '"' & "directory" & '"'),
         "incremental JSON includes skipped directory kind");
   end Test_Skipped_Report_Planning;

   procedure Test_Prior_Path_Now_Skipped_Supersedes_Removed is
      Manifest_Path : constant String :=
        Ada.Directories.Compose (Root, "prior-now-ignored.json");
      Out_File      : Ada.Text_IO.File_Type;
      Current       : Backup.Scanner.Entry_Vectors.Vector;
      Scan_Report   : Backup.Scanner.Scan_Report;
      Plan          : Backup.Incremental.Plan;
      Diagnostic    : Unbounded_String;
      Status        : Backup.Incremental.Plan_Status;
   begin
      Ada.Text_IO.Create (Out_File, Ada.Text_IO.Out_File, Manifest_Path);
      Ada.Text_IO.Put_Line
        (Out_File,
         "{""format"": ""backup-manifest-v1"", " &
         """entries"": [" &
         "{""archive_path"": ""ignored-now.txt"", " &
         """kind"": ""file"", " &
         """compression_method"": ""stored"", " &
         """crc32"": 0, " &
         """uncompressed_size"": 0, " &
         """compressed_size"": 0}]}");
      Ada.Text_IO.Close (Out_File);

      Status := Backup.Incremental.Build_From_Manifest
        (Manifest_Path, Current, Plan, Diagnostic);
      Check
        (Status = Backup.Incremental.Plan_Ok,
         "prior-now-ignored manifest planning succeeds: " &
         To_String (Diagnostic));
      Check
        (Find_Decision (Plan, "ignored-now.txt") =
         Backup.Incremental.Decision_Removed,
         "prior-now-ignored initially appears removed");

      Scan_Report.Ignored_Diagnostics.Append
        (Backup.Scanner.Ignored_Diagnostic'(Archive_Path             => To_Unbounded_String ("ignored-now.txt"),
          Kind                     => Backup.Scanner.Ignored_File,
          Matching_Ignore_File     => To_Unbounded_String (".gitignore"),
          Matching_Line_Number     => 1,
          Matching_Original_Text   => To_Unbounded_String ("ignored-now.txt"),
          Pruned_Descendants       => False,
          Descendants_Unreachable  => False));

      Backup.Incremental.Append_Skipped_From_Report (Plan, Scan_Report);
      Check
        (Find_Decision (Plan, "ignored-now.txt") =
         Backup.Incremental.Decision_Skipped,
         "current ignored prior path is reported as skipped");
      Check (Plan.Removed_Count = 0, "removed count is superseded");
      Check (Plan.Skipped_Count = 1, "skipped count supersedes removed");
      Check
        (Natural (Plan.Items.Length) = 1,
         "no duplicate skipped path added");
   end Test_Prior_Path_Now_Skipped_Supersedes_Removed;

   Message : Unbounded_String;

   type Arguments is array (Positive range <>) of Unbounded_String;

   function "+" (Text : String) return Unbounded_String renames To_Unbounded_String;

   function Run (Items : Arguments) return Boolean is
      List   : Backup.CLI.String_Vectors.Vector;
      Config : Backup.CLI.Configuration;
   begin
      for Item of Items loop
         List.Append (To_String (Item));
      end loop;
      return Backup.CLI.Parse (List, Config, Message)
        and then Backup.Workflow.Execute (Config, Message) = Backup.Workflow.Execution_Ok;
   end Run;

   function Read_Text (Path : String) return String is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      if not Ada.Directories.Exists (Path) then
         return "<missing>";
      end if;
      Ada.Streams.Stream_IO.Open (File, Ada.Streams.Stream_IO.In_File, Path);
      return Result : String (1 .. Natural (Ada.Directories.Size (Path))) do
         String'Read (Ada.Streams.Stream_IO.Stream (File), Result);
         Ada.Streams.Stream_IO.Close (File);
      end return;
   end Read_Text;

   procedure Test_Delta_Chain is
      Dir      : constant String := Root & "/delta";
      Source   : constant String := Dir & "/src";
      Full     : constant String := Dir & "/full.zip";
      First    : constant String := Dir & "/first.zip";
      Second   : constant String := Dir & "/second.zip";
      Secret   : constant String := Dir & "/password.txt";
      Big      : constant String (1 .. 50_000) := [others => 'B'];

      procedure Check_Restored (Output : String) is
      begin
         Check (Read_Text (Output & "/src/big.txt") = Big, "delta restore takes unchanged file from full archive");
         Check (Read_Text (Output & "/src/a.txt") = "a2", "delta restore takes file from first delta");
         Check (Read_Text (Output & "/src/new.txt") = "new2", "delta restore takes newest version");
         Check (not Ada.Directories.Exists (Output & "/src/gone.txt"), "delta restore omits removed file");
         Check (not Ada.Directories.Exists (Output & "/.backup"), "delta restore omits the index");
      end Check_Restored;
   begin
      Ada.Directories.Create_Path (Source);
      Write_Text (Secret, "correct horse");
      Write_Text (Source & "/big.txt", Big);
      Write_Text (Source & "/a.txt", "a1");
      Write_Text (Source & "/gone.txt", "gone");
      Check (Run ([+"--compression=store", +Full, +Source]), "full archive for delta: " & To_String (Message));

      Write_Text (Source & "/a.txt", "a2");
      Write_Text (Source & "/new.txt", "new1");
      Ada.Directories.Delete_File (Source & "/gone.txt");
      Check
        (Run ([+"--compression=store", +"--manifest", +"--list-json", +"--incremental-from", +Full,
               +"--incremental-delta", +First, +Source]),
         "first delta: " & To_String (Message));
      Check (Contains (Message, """strategy"": ""delta-archive"""), "delta report names its strategy");
      Check
        (Contains (Message, """added"": 1, ""modified"": 1, ""removed"": 1, ""reused"": 1"),
         "delta report counts changes: " & To_String (Message));
      Check (Ada.Directories.Size (First) < 10_000, "delta omits unchanged content");

      --  A new time with the same content must reach the restored file.
      Write_Text (Source & "/new.txt", "new2");
      GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp
        (Source & "/a.txt", GNAT.OS_Lib.GM_Time_Of (2020, 2, 2, 2, 2, 2));
      Check
        (Run ([+"--compression=store", +"--incremental-from", +First, +"--incremental-delta", +Second, +Source]),
         "delta of a delta: " & To_String (Message));
      declare
         Index : Backup.Deltas.Delta_Index;
      begin
         Check
           (Backup.Deltas.Read_Index (Second, (others => <>), Index, Message) = Backup.Deltas.Read_Delta
            and then Index.Depth = 3
            and then Index.Parent_Name = "first.zip"
            and then Index.Stored.Contains ("src/a.txt")
            and then Index.Inherited.Contains ("src/big.txt"),
            "delta index records parent, depth and changed time");
      end;

      Check (Run ([+"--verify", +Second]), "delta chain verifies: " & To_String (Message));
      Check
        (Run ([+"--extract", +Second, +"--output-dir", +(Dir & "/out")]),
         "delta chain restores: " & To_String (Message));
      Check_Restored (Dir & "/out");
      Check
        (Run ([+"--extract", +Second, +"--output-dir", +(Dir & "/only"), +"--only", +"src/big.txt"])
         and then Read_Text (Dir & "/only/src/big.txt") = Big
         and then not Ada.Directories.Exists (Dir & "/only/src/a.txt"),
         "restore filter applies across the chain");

      Check
        (not Run ([+"--incremental-from", +First, +(Dir & "/plain.zip"), +Source])
         and then Contains (Message, "is a delta"),
         "ordinary incremental plan against a delta is refused");
      Check
        (not Run ([+"--incremental-delta", +(Dir & "/plain.zip"), +Source])
         and then Contains (Message, "requires --incremental-from"),
         "delta without an archive is refused");
      Ada.Directories.Create_Path (Dir & "/other");
      Check
        (not Run ([+"--incremental-from", +Full, +"--incremental-delta", +(Dir & "/other/x.zip"), +Source])
         and then Contains (Message, "same directory"),
         "delta away from its parent is refused");

      --  Damage in any parent stops verify and restore before files are written.
      Ada.Directories.Rename (Full, Dir & "/saved.zip");
      Check
        (not Run ([+"--verify", +Second]) and then Contains (Message, "parent archive is missing"),
         "verify reports a missing parent: " & To_String (Message));
      Check
        (not Run ([+"--extract", +Second, +"--output-dir", +(Dir & "/broken")])
         and then not Ada.Directories.Exists (Dir & "/broken"),
         "restore with a missing parent writes nothing");
      Check (Run ([+"--compression=deflate", +Full, +Source]), "replacement full archive");
      Check
        (not Run ([+"--verify", +Second]) and then Contains (Message, "parent archive has changed"),
         "verify reports a replaced parent: " & To_String (Message));
      Ada.Directories.Delete_File (Full);
      Ada.Directories.Rename (Dir & "/saved.zip", Full);

      declare
         Locked : constant String := Dir & "/locked.zip";
         Second_Locked : constant String := Dir & "/locked2.zip";
      begin
         Write_Text (Source & "/a.txt", "a1");
         Check
           (Run ([+"--encrypt", +"--password-file", +Secret, +Locked, +Source]),
            "encrypted full archive: " & To_String (Message));
         Write_Text (Source & "/a.txt", "a2");
         Check
           (Run ([+"--encrypt", +"--password-file", +Secret, +"--incremental-from", +Locked,
                  +"--incremental-delta", +Second_Locked, +Source]),
            "encrypted delta: " & To_String (Message));
         Check
           (not Backup.Encryption.Is_Delta_Envelope (Locked)
            and then Backup.Encryption.Is_Delta_Envelope (Second_Locked),
            "only the encrypted delta is marked");
         Check
           (Run ([+"--extract", +Second_Locked, +"--password-file", +Secret,
                  +"--output-dir", +(Dir & "/unlocked")]),
            "encrypted chain restores: " & To_String (Message));
         Check_Restored (Dir & "/unlocked");
      end;
   end Test_Delta_Chain;

   procedure Test_Blocks is
      Dir    : constant String := Root & "/blocks";
      Source : constant String := Dir & "/src";
      Secret : constant String := Dir & "/password.txt";
      Full   : constant String := Dir & "/full.zip";
      First  : constant String := Dir & "/first.zip";
      Second : constant String := Dir & "/second.zip";

      --  Content that neither compresses nor repeats.
      function Noise (Length : Positive) return String is
         State : Interfaces.Unsigned_32 := 2_463_534_242;
      begin
         return Result : String (1 .. Length) do
            for Ch of Result loop
               State := State xor Interfaces.Shift_Left (State, 13);
               State := State xor Interfaces.Shift_Right (State, 17);
               State := State xor Interfaces.Shift_Left (State, 5);
               Ch := Character'Val (Interfaces.Shift_Right (State, 24));
            end loop;
         end return;
      end Noise;

      Base     : constant String := Noise (2_000_000);
      Inserted : constant String :=
        Base (1 .. 1_000_001) & "a few new bytes" & Base (1_000_002 .. Base'Last) & [1 .. 1_200_000 => ASCII.NUL];
      Again    : constant String := "new start" & Inserted;

      procedure No_Leftovers (Name : String) is
         Search : Ada.Directories.Search_Type;
      begin
         Ada.Directories.Start_Search (Search, Dir, "*.member.*");
         Check (not Ada.Directories.More_Entries (Search), Name & " leaves no temporary files");
         Ada.Directories.End_Search (Search);
      end No_Leftovers;
   begin
      Ada.Directories.Create_Path (Source);
      Write_Text (Secret, "correct horse");
      Write_Text (Source & "/base.bin", Base);
      Write_Text (Source & "/other.bin", Inserted);
      Check (Run ([+"--compression=store", +"--dedup", +"--manifest", +"--list-json", +Full, +Source]),
             "archive with similar files: " & To_String (Message));
      Check (Contains (Message, "{""archive_path"": ""src/other.bin"", ""uncompressed_size"": 3200015}"),
             "report names the assembled file");
      Check (Ada.Directories.Size (Full) < 3_600_000, "similar files share their blocks");
      No_Leftovers ("a full archive");
      Check (Run ([+"--verify", +Full]), "archive with similar files verifies: " & To_String (Message));
      Check
        (Run ([+"--list", +Full]) and then Contains (Message, "src/other.bin")
         and then not Contains (Message, ".backup/parts/"),
         "listing has the assembled file and no parts");
      Check
        (Run ([+"--extract", +Full, +"--output-dir", +(Dir & "/full")])
         and then Read_Text (Dir & "/full/src/base.bin") = Base
         and then Read_Text (Dir & "/full/src/other.bin") = Inserted
         and then not Ada.Directories.Exists (Dir & "/full/.backup"),
         "archive with similar files restores: " & To_String (Message));

      --  Blocks come from both files of the parent, and a hard link and a copy
      --  share the result.
      Write_Text (Source & "/base.bin", Again);
      Write_Text (Source & "/copy.bin", Again);
      Check (Hostkit.Fs.Create_Hard_Link (Source & "/base.bin", Source & "/link.bin"), "test hard link");
      Check
        (Run ([+"--dry-run", +"--dedup", +"--incremental-from", +Full, +"--incremental-delta", +First, +Source]),
         "dry run with blocks: " & To_String (Message));
      No_Leftovers ("a dry run");
      Check
        (Run ([+"--compression=store", +"--dedup", +"--incremental-from", +Full, +"--incremental-delta",
               +First, +Source]),
         "delta after an insertion: " & To_String (Message));
      Check (Ada.Directories.Size (First) < 700_000, "a delta stores only the changed blocks");
      Ada.Directories.Delete_File (Source & "/other.bin");
      Write_Text (Source & "/copy.bin", Again & "end");
      Check
        (Run ([+"--dedup", +"--incremental-from", +First, +"--incremental-delta", +Second, +Source]),
         "delta from assembled files: " & To_String (Message));
      Check (Ada.Directories.Size (Second) < 700_000, "blocks are found two archives back");
      Check (Run ([+"--verify", +Second]), "chain with blocks verifies: " & To_String (Message));
      Check
        (Run ([+"--extract", +Second, +"--output-dir", +(Dir & "/out")])
         and then Read_Text (Dir & "/out/src/base.bin") = Again
         and then Read_Text (Dir & "/out/src/copy.bin") = Again & "end"
         and then Hostkit.Metadata.Same_File (Dir & "/out/src/base.bin", Dir & "/out/src/link.bin")
         and then not Ada.Directories.Exists (Dir & "/out/src/other.bin"),
         "chain with blocks restores: " & To_String (Message));
      Check
        (GNAT.OS_Lib."=" (GNAT.OS_Lib.File_Time_Stamp (Dir & "/out/src/base.bin"),
                          GNAT.OS_Lib.File_Time_Stamp (Source & "/base.bin")),
         "an assembled file gets its time");
      Check
        (Run ([+"--extract", +First, +"--output-dir", +(Dir & "/only"), +"--only", +"src/link.bin"])
         and then Read_Text (Dir & "/only/src/link.bin") = Again
         and then not Ada.Directories.Exists (Dir & "/only/src/base.bin"),
         "one assembled file is restored alone: " & To_String (Message));
      Check
        (not Run ([+"--extract", +Second, +"--output-dir", +(Dir & "/out")])
         and then Read_Text (Dir & "/out/src/base.bin") = Again,
         "existing files stop the restore of an assembled file");
      Check
        (Run ([+"--extract", +Second, +"--output-dir", +(Dir & "/out"), +"--overwrite"])
         and then Read_Text (Dir & "/out/src/base.bin") = Again,
         "assembled files replace existing ones: " & To_String (Message));
      Check
        (Run ([+"--incremental-from", +Second, +"--incremental-delta", +(Dir & "/third.zip"), +Source])
         and then Run ([+"--extract", +(Dir & "/third.zip"), +"--output-dir", +(Dir & "/third")])
         and then Read_Text (Dir & "/third/src/copy.bin") = Again & "end",
         "a delta without --dedup keeps assembled files: " & To_String (Message));

      Check
        (Run ([+"--dedup", +"--encrypt", +"--password-file", +Secret, +(Dir & "/locked.zip"), +Source]),
         "encrypted archive with blocks: " & To_String (Message));
      Write_Text (Source & "/base.bin", Inserted);
      Check
        (Run ([+"--dedup", +"--encrypt", +"--password-file", +Secret, +"--incremental-from", +(Dir & "/locked.zip"),
               +"--incremental-delta", +(Dir & "/locked2.zip"), +Source])
         and then Run ([+"--extract", +(Dir & "/locked2.zip"), +"--password-file", +Secret,
                        +"--output-dir", +(Dir & "/locked")])
         and then Read_Text (Dir & "/locked/src/base.bin") = Inserted
         and then Read_Text (Dir & "/locked/src/copy.bin") = Again & "end",
         "encrypted chain with blocks: " & To_String (Message));
      Check (Ada.Directories.Size (Dir & "/locked2.zip") < 700_000, "encrypted delta stores only changed blocks");
      No_Leftovers ("an encrypted delta");

      Ada.Directories.Create_Path (Dir & "/reserved/.backup/parts");
      Write_Text (Dir & "/reserved/.backup/parts/1", "mine");
      Check
        (not Run ([+"--dedup", +(Dir & "/x.zip"), +(Dir & "/reserved/.backup")])
         and then Contains (Message, "reserved for delta archives"),
         "a file with the name of a part is refused: " & To_String (Message));
   end Test_Blocks;

   procedure Test_Links_Copies_And_Holes is
      Dir     : constant String := Root & "/copies";
      Source  : constant String := Dir & "/src";
      Full    : constant String := Dir & "/full.zip";
      Renamed : constant String := Dir & "/renamed.zip";
      Third   : constant String := Dir & "/third.zip";
      Secret  : constant String := Dir & "/password.txt";
      Body_A  : constant String (1 .. 40_000) := [for I in 1 .. 40_000 => Character'Val (I * I mod 251)];
      Holes   : constant String :=
        "start" & [1 .. 200_000 => ASCII.NUL] & "middle" & [1 .. 70_000 => ASCII.NUL];
      Stamp   : constant GNAT.OS_Lib.OS_Time := GNAT.OS_Lib.GM_Time_Of (2020, 2, 2, 2, 2, 2);

      function Same_File (Left, Right : String) return Boolean renames Hostkit.Metadata.Same_File;

      function Time_Of (Path : String) return GNAT.OS_Lib.OS_Time renames GNAT.OS_Lib.File_Time_Stamp;

      procedure Write_Index_Archive (Path, Text : String) is
         Files   : Backup.Zip.Source_Entry_Vectors.Vector;
         Name    : Backup.Paths.Archive_Path;
      begin
         for Generated in 1 .. 2 loop
            Check
              (Backup.Paths.Make_Archive_Path
                 ((if Generated = 1 then Backup.Deltas.Index_Path else "stored.txt"), Name) = Backup.Paths.Valid,
               "test archive path");
            Files.Append
              (Backup.Zip.Source_Entry'
                 (Source_Path  => Backup.Paths.Normalize_File_System_Path (""),
                  Archive_Path => Name,
                  Kind         => Backup.Zip.Source_Generated,
                  Generated    => True,
                  Content      => To_Unbounded_String (if Generated = 1 then Text else "content"),
                  others       => <>));
         end loop;
         Check (Backup.Zip.Create_Archive (Path, Files) = Backup.Zip.Write_Ok, "test archive is written");
      end Write_Index_Archive;

      procedure Check_Copies (Output : String) is
      begin
         Check
           (Read_Text (Output & "/src/a.bin") = Body_A
            and then Read_Text (Output & "/src/b.bin") = Body_A
            and then Read_Text (Output & "/src/sub/copy.bin") = Body_A
            and then Read_Text (Output & "/src/empty1") = ""
            and then Read_Text (Output & "/src/empty2") = "",
            "every copy is restored to " & Output);
         Check (Same_File (Output & "/src/a.bin", Output & "/src/b.bin"), "hard link is restored in " & Output);
         Check
           (not Same_File (Output & "/src/a.bin", Output & "/src/sub/copy.bin")
            and then not Same_File (Output & "/src/empty1", Output & "/src/empty2"),
            "separate files stay separate in " & Output);
         Check (Read_Text (Output & "/src/holes.bin") = Holes, "file with holes is restored in " & Output);
         Check (Time_Of (Output & "/src/a.bin") /= Time_Of (Output & "/src/sub/copy.bin"),
                "a copy keeps its own time in " & Output);
      end Check_Copies;
   begin
      Ada.Directories.Create_Path (Source & "/sub");
      Write_Text (Secret, "correct horse");
      Write_Text (Source & "/a.bin", Body_A);
      Check (Hostkit.Fs.Create_Hard_Link (Source & "/a.bin", Source & "/b.bin"), "test hard link");
      Write_Text (Source & "/sub/copy.bin", Body_A);
      GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp (Source & "/sub/copy.bin", Stamp);
      Write_Text (Source & "/empty1", "");
      Write_Text (Source & "/empty2", "");
      Write_Text (Source & "/holes.bin", Holes);

      --  An ordinary archive holds the content of every name.
      Check (Run ([+"--compression=store", +(Dir & "/plain.zip"), +Source]), "plain archive: " & To_String (Message));
      Check (Ada.Directories.Size (Dir & "/plain.zip") > 390_000, "plain archive holds every copy");
      Check (Run ([+"--extract", +(Dir & "/plain.zip"), +"--output-dir", +(Dir & "/plain")]),
             "plain archive restores: " & To_String (Message));
      Check_Copies (Dir & "/plain");
      Check
        (Run ([+"--extract", +(Dir & "/plain.zip"), +"--output-dir", +(Dir & "/one"), +"--only", +"src/b.bin"])
         and then Read_Text (Dir & "/one/src/b.bin") = Body_A
         and then not Ada.Directories.Exists (Dir & "/one/src/a.bin"),
         "a hard link is restored without its first name");

      Check
        (Run ([+"--compression=store", +"--dedup", +"--manifest", +"--list-json", +Full, +Source]),
         "deduplicated archive: " & To_String (Message));
      Check
        (Contains (Message, "{""archive_path"": ""src/b.bin"", ""same_content_as"": ""src/a.bin"""),
         "report names the duplicates: " & To_String (Message));
      Check (Ada.Directories.Size (Full) < 325_000, "deduplicated archive holds the content once");
      Check (Run ([+"--verify", +Full]), "deduplicated archive verifies: " & To_String (Message));
      Check (Run ([+"--list", +Full]) and then Contains (Message, "src/sub/copy.bin"), "listing has the copies");
      Check (Run ([+"--extract", +Full, +"--output-dir", +(Dir & "/full")]),
             "deduplicated archive restores: " & To_String (Message));
      Check_Copies (Dir & "/full");
      Check
        (Run ([+"--extract", +Full, +"--output-dir", +(Dir & "/two"), +"--only", +"src/sub/copy.bin"])
         and then Read_Text (Dir & "/two/src/sub/copy.bin") = Body_A
         and then not Ada.Directories.Exists (Dir & "/two/src/a.bin"),
         "a copy is restored without its source");

      --  A renamed file needs no new content, and neither does a later copy of it.
      Ada.Directories.Rename (Source & "/holes.bin", Source & "/moved.bin");
      Check
        (Run ([+"--compression=store", +"--dedup", +"--incremental-from", +Full, +"--incremental-delta",
               +Renamed, +Source]),
         "delta after a rename: " & To_String (Message));
      Check (Ada.Directories.Size (Renamed) < 5_000, "a renamed file is not stored again");
      Write_Text (Source & "/again.bin", Holes);
      Ada.Directories.Delete_File (Source & "/a.bin");
      Check
        (Run ([+"--compression=store", +"--dedup", +"--incremental-from", +Renamed, +"--incremental-delta",
               +Third, +Source]),
         "delta with a copy of a copy: " & To_String (Message));
      Check (Ada.Directories.Size (Third) < 5_000, "content from two archives back is not stored again");
      Check (Run ([+"--verify", +Third]), "chain with copies verifies: " & To_String (Message));
      Check (Run ([+"--extract", +Third, +"--output-dir", +(Dir & "/third")]),
             "chain with copies restores: " & To_String (Message));
      Check
        (Read_Text (Dir & "/third/src/moved.bin") = Holes
         and then Read_Text (Dir & "/third/src/again.bin") = Holes
         and then Read_Text (Dir & "/third/src/b.bin") = Body_A
         and then Read_Text (Dir & "/third/src/sub/copy.bin") = Body_A
         and then not Ada.Directories.Exists (Dir & "/third/src/a.bin")
         and then not Ada.Directories.Exists (Dir & "/third/src/holes.bin"),
         "chain with copies restores the newest state");
      Check
        (Run ([+"--compression=store", +"--incremental-from", +Third, +"--incremental-delta",
               +(Dir & "/fourth.zip"), +Source])
         and then Run ([+"--extract", +(Dir & "/fourth.zip"), +"--output-dir", +(Dir & "/fourth")])
         and then Read_Text (Dir & "/fourth/src/again.bin") = Holes,
         "a delta without --dedup continues the chain: " & To_String (Message));

      Check
        (Run ([+"--dedup", +"--encrypt", +"--password-file", +Secret, +(Dir & "/locked.zip"), +Source])
         and then Run ([+"--verify", +(Dir & "/locked.zip"), +"--password-file", +Secret])
         and then Run ([+"--extract", +(Dir & "/locked.zip"), +"--password-file", +Secret,
                        +"--output-dir", +(Dir & "/locked")])
         and then Read_Text (Dir & "/locked/src/sub/copy.bin") = Body_A,
         "encrypted deduplicated archive: " & To_String (Message));

      Check
        (not Run ([+"--incremental-from", +Full, +(Dir & "/x.zip"), +Source])
         and then Contains (Message, "is deduplicated"),
         "ordinary incremental plan against a deduplicated archive is refused");
      Check
        (not Run ([+"--dedup", +"--incremental-from", +Full, +(Dir & "/x.zip"), +Source])
         and then not Run ([+"--dedup", +"--verify", +Full]),
         "--dedup is refused where it has no effect");

      declare
         Files    : Backup.Zip.Source_Entry_Vectors.Vector;
         Expected : Backup.Zip.Content_Maps.Map;
         Name     : Backup.Paths.Archive_Path;
      begin
         Check (Backup.Paths.Make_Archive_Path ("b.bin", Name) = Backup.Paths.Valid, "changed source path");
         Files.Append
           (Backup.Zip.Source_Entry'
              (Source_Path  => Backup.Paths.Normalize_File_System_Path (Source & "/b.bin"),
               Archive_Path => Name,
               others       => <>));
         Expected.Insert ("b.bin", (Crc32 => 1, Size => Body_A'Length));
         Check
           (Backup.Zip.Create_Archive (Dir & "/changed.zip", Files, Expected) = Backup.Zip.Write_Source_Changed,
            "a source that changed after it was matched stops the archive");
      end;

      declare
         Head : constant String :=
           "backup-delta-v2" & ASCII.LF & "no-parent" & ASCII.LF & "stored stored.txt" & ASCII.LF;
         Tail : constant String :=
           "metadata 0 33 0 0 0 0 0" & ASCII.LF & "xattrs=" & ASCII.LF & "link=" & ASCII.LF & "end" & ASCII.LF;
         Bad  : constant String := Dir & "/bad.zip";

         procedure Refused (Text, Why, Name : String) is
         begin
            Write_Index_Archive (Bad, Text);
            Check
              (not Run ([+"--verify", +Bad]) and then Contains (Message, Why),
               Name & ": " & To_String (Message));
            Check
              (not Run ([+"--extract", +Bad, +"--output-dir", +(Dir & "/bad")])
               and then not Ada.Directories.Exists (Dir & "/bad"),
               Name & " restores nothing");
         end Refused;
      begin
         Refused (Head & "copy c" & ASCII.LF & "from-stored other" & ASCII.LF & "content 1 7" & ASCII.LF & Tail,
                  "copy without a source", "copy of a missing entry");
         Refused (Head & "copy c" & ASCII.LF & "from-parent stored.txt" & ASCII.LF & "content 1 7" & ASCII.LF & Tail,
                  "copy without a source", "copy from a missing parent");
         Refused (Head & "copy c" & ASCII.LF & "from-stored stored.txt" & ASCII.LF & "content 1 7" & ASCII.LF & Tail,
                  "no content for the copied file", "copy with another checksum");
         Refused (Head & "copy ../c" & ASCII.LF & "from-stored stored.txt" & ASCII.LF & "content 1 7" & ASCII.LF
                  & Tail, "bad path", "copy outside the output directory");
         Refused (Head & "copy c" & ASCII.LF & "from-stored stored.txt" & ASCII.LF & "content 1" & ASCII.LF & Tail,
                  "bad number", "short number list");

         declare
            Head_3 : constant String :=
              "backup-delta-v3" & ASCII.LF & "no-parent" & ASCII.LF & "stored stored.txt" & ASCII.LF;
            SHA    : constant String := "sha256 " & [1 .. 64 => '0'] & ASCII.LF;
            Meta   : constant String :=
              "metadata 0 33 0 0 0 0 0" & ASCII.LF & "xattrs=" & ASCII.LF & "link=" & ASCII.LF;
            function Assembled (Size, Piece : String) return String is
              (Head_3 & "assembled c" & ASCII.LF & "content 1 " & Size & " 1" & ASCII.LF & SHA & Meta & Piece & ASCII.LF
               & "end" & ASCII.LF);
         begin
            Refused (Assembled ("7", "from-stored 0 7 other"), "piece without a source", "piece of a missing entry");
            Refused (Assembled ("7", "from-parent 0 7 stored.txt"), "piece without a source",
                     "piece from a missing parent");
            Refused (Assembled ("7", "from-stored 1 7 stored.txt"), "outside its file", "piece past the end");
            Refused (Assembled ("7", "from-stored 9999999999999999999 2 stored.txt"), "outside its file",
                     "piece with a huge offset");
            Refused (Assembled ("9", "from-stored 0 7 stored.txt"), "do not add up", "missing pieces");
            Refused (Head_3 & "part elsewhere" & ASCII.LF & "end" & ASCII.LF, "bad part name",
                     "part outside its folder");
            Refused (Head_3 & "part .backup/parts/1" & ASCII.LF & "end" & ASCII.LF, "does not match",
                     "part that is not in the archive");

            --  Only the restored file shows that its content is not the recorded one.
            Write_Index_Archive (Bad, Assembled ("7", "from-stored 0 7 stored.txt"));
            Check
              (not Run ([+"--extract", +Bad, +"--output-dir", +(Dir & "/wrong-sum")])
               and then Contains (Message, "does not match its SHA-256")
               and then not Ada.Directories.Exists (Dir & "/wrong-sum/c"),
               "an assembled file with other content is removed: " & To_String (Message));
         end;

         --  The parent claims that stored.txt has the SHA-256 of "abc".
         Write_Index_Archive
           (Dir & "/wrong.zip",
            Head & "digest ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad stored.txt"
            & ASCII.LF & "end" & ASCII.LF);
         Write_Text (Dir & "/abc", "abc");
         Check
           (Run ([+"--dedup", +"--incremental-from", +(Dir & "/wrong.zip"), +"--incremental-delta",
                  +(Dir & "/right.zip"), +(Dir & "/abc")])
            and then Run ([+"--extract", +(Dir & "/right.zip"), +"--output-dir", +(Dir & "/right")])
            and then Read_Text (Dir & "/right/abc") = "abc",
            "content that the parent does not really hold is stored: " & To_String (Message));
      end;
   end Test_Links_Copies_And_Holes;

   procedure Test_Times_And_Modes is
      Dir    : constant String := Root & "/times";
      Source : constant String := Dir & "/src";
      Winter : constant GNAT.OS_Lib.OS_Time := GNAT.OS_Lib.To_Ada (1_610_708_646);
      Summer : constant GNAT.OS_Lib.OS_Time := GNAT.OS_Lib.To_Ada (1_626_343_446);
      Modes  : constant array (1 .. 5) of Natural := [8#664#, 8#600#, 8#440#, 8#711#, 8#644#];
      Native : constant Boolean := Hostkit.Metadata.Mode_Bits_Are_Native;
      Had_Zone : constant Boolean := Ada.Environment_Variables.Exists ("TZ");
      Old_Zone : constant String := (if Had_Zone then Ada.Environment_Variables.Value ("TZ") else "");

      function Name (Mode : Positive) return String is
        ("/file" & Character'Val (Character'Pos ('0') + Mode));

      function Mode_Of (Path : String) return Natural is
         Available : Boolean;
      begin
         return Hostkit.Metadata.File_Permission_Bits (Path, Available);
      end Mode_Of;

      procedure Check_Restored (Archive, Output : String) is
      begin
         Check (Run ([+"--extract", +Archive, +"--output-dir", +Output]),
                "restore of times and modes: " & To_String (Message));
         for I in Modes'Range loop
            Check
              (GNAT.OS_Lib.File_Time_Stamp (Output & "/src" & Name (I)) = (if I mod 2 = 0 then Winter else Summer),
               "modification time of" & I'Image & " in " & Output);
            Check (not Native or else Mode_Of (Output & "/src" & Name (I)) = Modes (I),
                   "mode of" & I'Image & " in " & Output & ":" & Mode_Of (Output & "/src" & Name (I))'Image);
         end loop;
      end Check_Restored;
   begin
      Ada.Directories.Create_Path (Source);
      for I in Modes'Range loop
         --  Two equal files, so that deduplication also has a copy to restore.
         Write_Text (Source & Name (I), (if I <= 2 then "same" else "file" & I'Image));
         GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp
           (Source & Name (I), (if I mod 2 = 0 then Winter else Summer));
         Check (not Native or else Hostkit.Metadata.Set_Permissions (Source & Name (I), Modes (I)), "test mode");
      end loop;

      --  A zone far from UTC shows a time that is read or written as local.
      Ada.Environment_Variables.Set ("TZ", "XYZ-5");
      Check (Run ([+(Dir & "/full.zip"), +Source]), "archive of times and modes: " & To_String (Message));
      Check_Restored (Dir & "/full.zip", Dir & "/full");
      Check (Run ([+"--dedup", +(Dir & "/dedup.zip"), +Source]), "deduplicated times: " & To_String (Message));
      Check_Restored (Dir & "/dedup.zip", Dir & "/dedup");
      Ada.Environment_Variables.Set ("TZ", "ABC+7");
      Check_Restored (Dir & "/full.zip", Dir & "/other-zone");

      --  Archives of earlier versions have only the DOS time, in UTC. On hosts
      --  without owners nothing tells them from those of other tools.
      if Native then
         declare
            Text : String := Read_Text (Dir & "/full.zip");
         begin
            for I in Text'First .. Text'Last - 4 loop
               if Text (I .. I + 4) = "UT" & ASCII.ENQ & ASCII.NUL & ASCII.SOH then
                  Text (I) := 'X';
               end if;
            end loop;
            Write_Text (Dir & "/old.zip", Text);
         end;
         Check_Restored (Dir & "/old.zip", Dir & "/old");
      end if;

      if Had_Zone then
         Ada.Environment_Variables.Set ("TZ", Old_Zone);
      else
         Ada.Environment_Variables.Clear ("TZ");
      end if;
   end Test_Times_And_Modes;

   --  Files that hold unencrypted content for a while are their owner's alone.
   procedure Test_Private_Files is
      Dir    : constant String := Root & "/private";
      Secret : constant String := Dir & "/password.txt";
      Plain  : constant String := Dir & "/plain.zip";
      Methods : constant array (1 .. 4) of Unbounded_String :=
        [+"deflate", +"bzip2", +"lzma", +"zstd"];

      function Is_Private (Path : String) return Boolean renames Hostkit.Metadata.Private_To_Current_User;
   begin
      Ada.Directories.Create_Path (Dir & "/src");
      Write_Text (Dir & "/src/a.txt", "content");
      Write_Text (Secret, "correct horse");
      Write_Text (Dir & "/open", "old");
      Check (Backup.Private_Files.Reserve (Dir & "/open") and then Is_Private (Dir & "/open")
             and then Read_Text (Dir & "/open") = "",
             "a private file replaces one that is there");
      Write_Text (Dir & "/open", "new");
      Check (Is_Private (Dir & "/open"), "writing a reserved file keeps it private");

      for Method of Methods loop
         Check
           (Run ([+("--compression=" & To_String (Method)), +"--encrypt", +"--password-file", +Secret,
                  +(Dir & "/" & To_String (Method) & ".benc"), +(Dir & "/src")])
            and then Run ([+"--verify", +(Dir & "/" & To_String (Method) & ".benc"), +"--password-file", +Secret]),
            "encrypted " & To_String (Method) & " archive: " & To_String (Message));
      end loop;
      Check
        (Backup.Encryption.Decrypt_File
           (Dir & "/deflate.benc", Plain,
            (Kind => Backup.Encryption.Password_File, Value => +Secret), Message)
         = Backup.Encryption.Envelope_Ok
         and then Is_Private (Plain),
         "a decrypted archive is private: " & To_String (Message));

      declare
         Folder : constant String := Backup.Private_Files.Work_Folder (Dir & "/src/a.txt");
         Second : constant String := Backup.Private_Files.Work_Folder (Dir & "/src/a.txt");
      begin
         Check (Folder = Dir & "/src/a.txt.member.0" and then Second = Dir & "/src/a.txt.member.1"
                and then Is_Private (Folder),
                "a work folder is private and never one that is there");
      end;
   end Test_Private_Files;

begin
   Ensure_Clean_Root;
   Test_Archive_Planning;
   Test_Manifest_And_Symlink_Planning;
   Test_Rejection_Paths;
   Test_Skipped_Report_Planning;
   Test_Prior_Path_Now_Skipped_Supersedes_Removed;
   Test_Delta_Chain;
   Test_Links_Copies_And_Holes;
   Test_Blocks;
   Test_Times_And_Modes;
   Test_Private_Files;

   if Failures = 0 then
      Ada.Text_IO.Put_Line ("backup incremental tests passed");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Success);
   else
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error,
         Natural'Image (Failures) & " backup incremental test failure(s)");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      raise Program_Error;
   end if;
end Backup_Incremental_Tests;
