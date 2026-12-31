with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Hostkit.Fs;
with Hostkit.Locks;
with Hostkit.Metadata;
with Http_Client.Crypto;
with Project_Tools.Files;

package body Backup.Proton_Trees is
   package FS renames Ada.Directories;
   package Paths renames Hostkit.Fs;
   package Files renames Project_Tools.Files;
   package Crypto renames Http_Client.Crypto;
   use type FS.File_Kind;
   use type Native.Archive_State;
   use type Proton_Drive.SDK_Status;
   use type Hostkit.Locks.Lock_Outcome;

   type Kind is (Absent, Directory, Regular);
   type Pair is record
      Here, There : Kind := Absent;
      Version : Unbounded_String;
   end record;
   package Entries is new Ada.Containers.Indefinite_Ordered_Maps (String, Pair);

   function Within (Root, Path : String) return Boolean is
     (Root = Path or else Ada.Strings.Fixed.Index (Path, Root & "/") = Path'First
      or else Ada.Strings.Fixed.Index (Path, Root & "\") = Path'First);

   function Run
     (Session, Remote, Root, State : String; Two_Way, Preview : Boolean;
      Totals : out Summary; Diagnostic : out Unbounded_String;
      Transfer : not null access function
        (Session_Path, Remote_Path, Local : String; Action : Native.Drive_Action;
         Diagnostic : out Unbounded_String;
         Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
         Report : access Native.Transfer_Report := null; Source : Native.Archive_State := Native.No_Archive;
         Observe : access procedure (Name, Version : String) := null) return Proton_Drive.SDK_Status
         := Native.Stored_Transfer'Access) return Boolean
   is
      Items : Entries.Map;
      Guard : Hostkit.Locks.Lock;
      Failed : exception;
      Base : constant String := Paths.Canonical_Path (Root);
      Cache : constant String := Paths.Canonical_Path (State);
      Prefix : constant String := Base & ASCII.NUL & Paths.Canonical_Path (Session) & ASCII.NUL & Remote & ASCII.NUL;
      Result : Proton_Drive.SDK_Status;

      procedure Stop (Message : String) with No_Return is
      begin
         Diagnostic := To_Unbounded_String (Message);
         raise Failed;
      end Stop;

      procedure Check (Status : Proton_Drive.SDK_Status) is
      begin
         if Status /= Proton_Drive.SDK_Ok then
            raise Failed;
         end if;
      end Check;

      procedure Note (Verb, Name : String) is
      begin
         Ada.Text_IO.Put_Line (Verb & " " & Name);
      end Note;

      procedure Conflict (Name : String) is
      begin
         Totals.Conflicts := Totals.Conflicts + 1;
         Note ("Conflict", Name);
      end Conflict;

      function Internal (Name : String) return Boolean is
        (Ada.Strings.Fixed.Index (Name, ".proton-") /= 0 or else Name = "backup-remote-index-v1");

      procedure Add (Name : String; K : Kind; Local : Boolean; Version : String := "") is
         P : Pair;
      begin
         if not Native.Valid_Creation_Path (Remote & "/" & Name) then
            Stop ("Invalid sync path or nesting depth");
         end if;
         if Items.Contains (Name) then
            P := Items.Element (Name);
         end if;
         if Local then
            P.Here := K;
         elsif P.There /= Absent then
            Stop ("Duplicate Proton path");
         else
            P.There := K;
            P.Version := To_Unbounded_String (Version);
         end if;
         Items.Include (Name, P);
      end Add;

      procedure Observe (Name, Version : String) is
      begin
         if not Internal (Name) and then Ada.Strings.Fixed.Index (Name, "/backup-remote-index-v1") = 0 then
            Add (Name, (if Version = "" then Directory else Regular), False, Version);
         end if;
      end Observe;

      function Sensitive (Path : String) return Boolean is
         function Matches (Key : String) return Boolean is
            Value : constant String := Ada.Environment_Variables.Value (Key, "");
         begin
            return Value /= "" and then Hostkit.Metadata.Same_File (Path, Value);
         end Matches;
      begin
         return Hostkit.Metadata.Same_File (Path, Session)
           or else Matches ("BACKUP_PROTON_SESSION_KEY_FILE")
           or else Matches ("BACKUP_PROTON_MAILBOX_PASSWORD_FILE");
      end Sensitive;

      procedure Scan (Relative : String) is
         Search : FS.Search_Type;
         D : FS.Directory_Entry_Type;
         Current : constant String := (if Relative = "" then Base else Base & "/" & Relative);
      begin
         FS.Start_Search (Search, Current, "*");
         while FS.More_Entries (Search) loop
            FS.Get_Next_Entry (Search, D);
            declare
               Leaf : constant String := FS.Simple_Name (D);
               Name : constant String := (if Relative = "" then Leaf else Relative & "/" & Leaf);
            begin
               if Leaf not in "." | ".." and then not Internal (Leaf) then
                  if Paths.Is_Link (FS.Full_Name (D)) or else FS.Kind (D) = FS.Special_File then
                     Stop ("Sync tree contains a link or special file");
                  elsif FS.Kind (D) = FS.Directory then
                     Add (Name, Directory, True);
                     Scan (Name);
                  elsif Sensitive (FS.Full_Name (D)) then
                     Stop ("Keep credentials and session files outside the sync tree");
                  else
                     Add (Name, Regular, True);
                  end if;
               end if;
            end;
         end loop;
         FS.End_Search (Search);
      exception
         when others =>
            FS.End_Search (Search);
            raise;
      end Scan;

      procedure Process (Name : String; P : Pair) is
         Path : constant String := Base & "/" & Name;
         Target : constant String := Remote & "/" & Name;
         Record_Path : constant String := Cache & "/" & Crypto.Digest_SHA256_Hex (Prefix & Name);
         Version : constant String := To_String (P.Version);
         Previous, Prior_ID, Digest : Unbounded_String;
         Source : Native.Archive_State := Native.No_Archive;
         Info : aliased Native.Transfer_Report;
         Status : Proton_Drive.SDK_Status;

         procedure Remember (ID : String) is
            Temp : constant String := Record_Path & ".new";
         begin
            if Preview or else (Prior_ID = ID and then Previous = Digest) then
               return;
            end if;
            if Length (Digest) /= 64 or else not Native.Valid_Revision_ID (ID)
              or else not Paths.Entry_Is_Absent (Temp)
            then
               Stop ("Cannot record sync state for " & Name);
            end if;
            Files.Write_Raw_File (Temp, To_String (Digest) & " " & ID);
            if not Paths.Replace_File (Temp, Record_Path) then
               Stop ("Cannot publish sync state for " & Name);
            end if;
         end Remember;

         procedure Push is
         begin
            Note ("Upload", Name);
            if not Preview then
               Check (Transfer (Session, Target, Path, Native.Sync_File, Diagnostic,
                                Revision_ID => Version, Require_Missing => Version = "",
                                Report => Info'Access, Source => Source));
               Remember (To_String (Info.Revision_ID));
            end if;
            Totals.Uploaded := Totals.Uploaded + 1;
         end Push;

         procedure Pull is
            Incoming : constant String := Record_Path & ".incoming";
            Old : constant String := Record_Path & ".previous-" & To_String (Previous);
         begin
            Note ("Download", Name);
            if not Preview then
               Check (Transfer (Session, Target, Incoming, Native.Read_Only, Diagnostic,
                                Revision_ID => Version, Report => Info'Access));
               Digest := To_Unbounded_String (Crypto.Digest_File_SHA256_Hex (Incoming));
               if Length (Digest) /= 64 or else Info.Revision_ID /= Version then
                  Stop ("Cannot validate staged download for " & Name);
               end if;
               if P.Here = Regular and then
                 (Native.Inspect_Archive (Path) /= Source or else not Paths.Move_Exclusive (Path, Old))
               then
                  Stop ("Local file changed or previous copy exists for " & Name);
               end if;
               if not Paths.Move_Exclusive (Incoming, Path) then
                  if P.Here = Regular and then not Paths.Move_Exclusive (Old, Path) then
                     Stop ("Local copy preserved in " & Old);
                  end if;
                  Stop ("Cannot install download for " & Name & ". Check the state directory");
               end if;
               Remember (Version);
            end if;
            Totals.Downloaded := Totals.Downloaded + 1;
         end Pull;
      begin
         if P.Here /= Absent and then P.There /= Absent and then P.Here /= P.There then
            Stop ("File and folder conflict at " & Name);
         end if;
         for I in Name'Range loop
            if Name (I) = '/' and then Paths.Is_Link (Base & "/" & Name (Name'First .. I - 1)) then
               Stop ("Local sync parent was replaced");
            end if;
         end loop;
         if P.Here = Directory or else P.There = Directory then
            if P.There = Absent then
               Note ("Create remote folder", Name);
               if not Preview then
                  Check (Transfer (Session, Target, "", Native.Make_Path, Diagnostic));
               end if;
            elsif P.Here = Absent and then Two_Way then
               Note ("Create local folder", Name);
               if not Preview then
                  FS.Create_Directory (Path);
               end if;
            else
               return;
            end if;
            Totals.Folders := Totals.Folders + 1;
            return;
         end if;
         if P.Here = Absent and then not Two_Way then
            return;
         end if;
         if not Paths.Entry_Is_Absent (Record_Path) then
            if Paths.Is_Link (Record_Path) or else FS.Kind (Record_Path) /= FS.Ordinary_File
              or else FS.Size (Record_Path) not in 66 .. 577
            then
               Stop ("Invalid sync state for " & Name);
            end if;
            declare
               Data : constant String := Files.Read_Raw_File (Record_Path);
            begin
               if Data (65) /= ' ' or else not Native.Valid_Revision_ID (Data (66 .. Data'Last))
                 or else (for some C of Data (1 .. 64) => C not in '0' .. '9' | 'A' .. 'F' | 'a' .. 'f')
               then
                  Stop ("Invalid sync state for " & Name);
               end if;
               Previous := To_Unbounded_String (Data (1 .. 64));
               Prior_ID := To_Unbounded_String (Data (66 .. Data'Last));
            end;
         end if;
         if P.Here = Regular then
            Source := Native.Inspect_Archive (Path);
            if Source = Native.No_Archive or else Sensitive (Path)
              or else Native.Upload_Block_Size (FS.Size (Path)) = 0
            then
               Stop ("Unsupported local file or size at " & Name);
            end if;
            Digest := To_Unbounded_String (Crypto.Digest_File_SHA256_Hex (Path));
            if Length (Digest) /= 64 or else Native.Inspect_Archive (Path) /= Source then
               Stop ("Cannot read stable local file " & Name);
            end if;
         end if;
         if P.Here = Absent then
            if Length (Previous) = 0 then
               Pull;
            else
               Conflict (Name);
            end if;
         elsif P.There = Absent then
            if Length (Previous) > 0 then
               Conflict (Name);
            else
               Push;
            end if;
         elsif Prior_ID = Version then
            if Digest = Previous then
               Totals.Unchanged := Totals.Unchanged + 1;
            else
               Push;
            end if;
         elsif Two_Way and then Digest = Previous then
            Pull;
         else
            --  First encounter or independent changes on both sides.
            Status := Transfer (Session, Target, Path, Native.Verify_File, Diagnostic,
                                Revision_ID => Version, Source => Source);
            if Status = Proton_Drive.SDK_Ok then
               Remember (Version);
               Totals.Unchanged := Totals.Unchanged + 1;
            elsif Status = Proton_Drive.SDK_Content_Mismatch then
               Conflict (Name);
            else
               Check (Status);
            end if;
         end if;
      end Process;
   begin
      Totals := (others => <>);
      Diagnostic := Null_Unbounded_String;
      if Base'Length <= 1 or else Cache = "" or else Paths.Is_Link (Root) or else Paths.Is_Link (State)
        or else FS.Kind (Base) /= FS.Directory or else FS.Kind (Cache) /= FS.Directory
        or else Within (Base, Cache) or else Within (Cache, Base)
        or else not Hostkit.Metadata.Private_To_Current_User (Cache)
      then
         Stop ("Choose separate existing sync and private state directories");
      end if;
      if not Native.Valid_Creation_Path (Remote) or else Within (Base, Paths.Canonical_Path (Session))
        or else Within (Base, Paths.Canonical_Path
          (Ada.Environment_Variables.Value ("BACKUP_PROTON_SESSION_KEY_FILE", "")))
        or else Within (Base, Paths.Canonical_Path
          (Ada.Environment_Variables.Value ("BACKUP_PROTON_MAILBOX_PASSWORD_FILE", "")))
      then
         Stop ("Use a valid My Files folder and keep session and credential files outside the sync tree");
      end if;
      if not Preview and then (Paths.Is_Link (Cache & "/sync.lock") or else
        Hostkit.Locks.Acquire (Cache & "/sync.lock", Hostkit.Locks.Lock_Exclusive, False, Guard)
          /= Hostkit.Locks.Lock_Ok)
      then
         Stop ("Cannot lock the sync state directory");
      end if;
      Scan ("");
      Result := Transfer (Session, Remote, "", Native.Read_Only, Diagnostic, Observe => Observe'Access);
      if Result = Proton_Drive.SDK_Not_Found then
         Note ("Create remote folder", Remote);
         if not Preview then
            Check (Transfer (Session, Remote, "", Native.Make_Path, Diagnostic));
         end if;
         Totals.Folders := Totals.Folders + 1;
      else
         Check (Result);
      end if;
      for Cursor in Items.Iterate loop
         Process (Entries.Key (Cursor), Entries.Element (Cursor));
      end loop;
      Hostkit.Locks.Release (Guard);
      Diagnostic := (if Totals.Conflicts > 0 then To_Unbounded_String ("Review conflicting files before syncing")
                     else Null_Unbounded_String);
      return Totals.Conflicts = 0;
   exception
      when Failed =>
         Hostkit.Locks.Release (Guard);
         return False;
      when others =>
         Hostkit.Locks.Release (Guard);
         Diagnostic := To_Unbounded_String ("Cannot finish Proton tree sync. Check paths, state and permissions");
         return False;
   end Run;
end Backup.Proton_Trees;
