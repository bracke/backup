with Ada.Calendar.Formatting;
with Ada.Real_Time;
with Hostkit.Process;
with Hostkit.Watch;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Hostkit.Fs;
with Hostkit.Locks;
with Hostkit.Metadata;
with Http_Client.Crypto;
with Project_Tools.Files;
with Backup.Ignore;

package body Backup.Proton_Trees is
   package FS renames Ada.Directories;
   package Paths renames Hostkit.Fs;
   package Files renames Project_Tools.Files;
   package Crypto renames Http_Client.Crypto;
   use type FS.File_Kind;
   use type FS.File_Size;
   use type Native.Archive_State;
   use type Proton_Drive.SDK_Status;
   use type Hostkit.Locks.Lock_Outcome;

   type Kind is (Absent, Directory, Regular);
   type Pair is record
      Here, There : Kind := Absent;
      Version, Digest, Previous, Prior_ID : Unbounded_String;
      Source : Native.Archive_State := Native.No_Archive;
      Moved, Pending : Boolean := False;
   end record;
   package Entries is new Ada.Containers.Indefinite_Ordered_Maps (String, Pair);

   function Is_Paused (State : String) return Boolean is
     (not Paths.Entry_Is_Absent (State & "/sync.paused"));

   function Pause (State : String; Enabled : Boolean) return Boolean is
      Marker : constant String := State & "/sync.paused";
   begin
      if Paths.Is_Link (State) or else FS.Kind (State) /= FS.Directory
        or else not Hostkit.Metadata.Private_To_Current_User (State) or else Paths.Is_Link (Marker)
      then
         return False;
      end if;
      if Is_Paused (State) then
         if FS.Kind (Marker) /= FS.Directory then
            return False;
         elsif not Enabled then
            FS.Delete_Directory (Marker);
         end if;
      elsif Enabled then
         FS.Create_Directory (Marker);
      end if;
      return True;
   exception
      when others => return False;
   end Pause;

   function Last_Status (State : String) return String is
      Path : constant String := State & "/sync.status";
   begin
      if Paths.Is_Link (State) or else not Hostkit.Metadata.Private_To_Current_User (State)
        or else Paths.Is_Link (Path) or else FS.Kind (Path) /= FS.Ordinary_File or else FS.Size (Path) > 512
      then
         return "";
      end if;
      declare
         Value : constant String := Files.Read_Raw_File (Path);
      begin
         return (if (for all C of Value => C in ' ' .. '~') then Value else "");
      end;
   exception
      when others => return "";
   end Last_Status;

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
         Observe : access procedure (Name, Version : String) := null;
         Progress : access procedure (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural) := null;
         Tree : access Native.Tree_Identity := null)
         return Proton_Drive.SDK_Status
         := Native.Stored_Transfer'Access;
      Policy : Options := (others => <>);
      Snapshot : access Watch_Cache := null) return Boolean
   is
      package Watches is new Ada.Containers.Vectors
        (Positive, Hostkit.Watch.Watch_State, Hostkit.Watch."=");
      Monitors : Watches.Vector;
      Monitor_Limit : Natural := 512;
      Items : Entries.Map;
      Skipped : Scopes.Set;
      Rules : Ignore.Rule_Vectors.Vector;
      Problems : Ignore.Diagnostic_Vectors.Vector;
      use type Ignore.Match_Result, Ignore.Match_Status, Ignore.Parse_Status;
      Resumable : constant Boolean := Policy.Resume or else Policy.Queue_Offline;
      procedure Release is
      begin
         for Monitor of Monitors loop
            Hostkit.Watch.Release (Monitor);
         end loop;
      end Release;

      Cursor_ID, Volume : Unbounded_String;
      Changes : Native.Drive_Events.Vector;
      Temporary : aliased Watch_Cache;
      Working : constant access Watch_Cache := (if Snapshot = null then Temporary'Access else Snapshot);
      Identity : aliased Native.Tree_Identity;
      Save_Queue : constant Boolean := Policy.Queue_Offline and then Native.Configured (Native.Session_Key);
      Can_Reuse : constant Boolean := (Snapshot /= null or else Save_Queue) and then not Preview
        and then not Policy.Propagate_Deletes and then not Policy.Detect_Renames
        and then Policy.Resolve = Report_Conflict;
      Reuse, Capture : Boolean := False;
      Full_Refresh : Boolean := False;
      Next_Local : Local_Index.Map;
      Rules_ID : Unbounded_String;
      Reuse_Local : Boolean := False;

      function Stamp (Path : String) return Unbounded_String is
         package Meta renames Hostkit.Metadata;
         use type Meta.Identity_Field;
         ID : constant Meta.Entry_Identity := Meta.Entry_Identity_Of (Path);
         Rev : constant Meta.Entry_Revision := Meta.Entry_Revision_Of (Path);
      begin
         if not ID.Available or else not Rev.Available or else Rev.Changed_Seconds = 0 then
            return Null_Unbounded_String;
         end if;
         return To_Unbounded_String (Crypto.Digest_SHA256_Hex (ID'Image & ASCII.NUL & Rev'Image));
      end Stamp;

      --  Entries are added in parent-first order. The empty name is the root.
      procedure Index_Local
        (Index : in out Local_Index.Map; Name : String; Token : Unbounded_String;
         Digest : Unbounded_String := Null_Unbounded_String)
      is
         Slash : constant Natural := Ada.Strings.Fixed.Index (Name, "/", Ada.Strings.Backward);
      begin
         Index.Insert (Name, Local_Entry'(Token, Digest, Names.Empty_Vector));
         if Name /= "" then
            declare
               Parent : constant String := (if Slash = 0 then "" else Name (Name'First .. Slash - 1));
            begin
               Index (Parent).Children.Append (To_Unbounded_String (Name));
            end;
         end if;
      end Index_Local;
      function Events return Boolean is
         Info : aliased Native.Transfer_Report;
         Message : Unbounded_String;
         Status : constant Proton_Drive.SDK_Status :=
           Transfer (Session, Remote, To_String (Cursor_ID), Native.Watch_Events, Message,
                     Report => Info'Access, Tree => Identity'Access);
      begin
         if Status = Proton_Drive.SDK_Ok then
            Cursor_ID := Info.Event_ID;
            Volume := Info.Volume_ID;
            Changes.Move (Info.Changes);
            return Info.Changed;
         end if;
         Cursor_ID := Null_Unbounded_String;
         return False;
      end Events;

      procedure Wait_For_Change is
      begin
         for Tick in 1 .. Policy.Watch_Seconds loop
            delay 1.0;
            if Tick mod 30 = 0 and then Length (Cursor_ID) > 0 and then Events then
               return;
            end if;
            for Monitor of Monitors loop
               if Hostkit.Watch.Poll (Monitor) then
                  return;
               end if;
            end loop;
         end loop;
      end Wait_For_Change;

      Guard : Hostkit.Locks.Lock;
      Failed : exception;
      Base : constant String := Paths.Canonical_Path (Root);
      Cache : constant String := Paths.Canonical_Path (State);
      Prefix : constant String := Base & ASCII.NUL & Paths.Canonical_Path (Session) & ASCII.NUL & Remote & ASCII.NUL;
      Result : Proton_Drive.SDK_Status;

      Locked : Boolean := False;
      package Keys is new Ada.Containers.Indefinite_Ordered_Sets (String);
      Remove_Folders : Keys.Set;
      Queue : constant String := Cache & "/" & Crypto.Digest_SHA256_Hex (Prefix) & ".pending";
      Binding : constant String := Queue & ".identity";
      Bound : Boolean := False;
      function Scope return String is (Prefix & To_String (Identity.Owner & Identity.Folder) & ASCII.NUL);

      Journal : constant String := Queue & ".transfers";
      Saved_List : constant String := Queue & ".listing";
      Complete, Restored : Boolean := False;

      --  A crash can leave a file that was never published. The state folder is
      --  locked, so no other run is writing it.
      function Clear_Leftover (Temp : String) return Boolean is
        (Paths.Entry_Is_Absent (Temp)
         or else (not Paths.Is_Link (Temp)
                  and then FS.Kind (Temp) = FS.Ordinary_File
                  and then Paths.Delete_File (Temp)));

      procedure Publish (Path, Value : String) is
         Temp : constant String := Path & ".new";
      begin
         if not Clear_Leftover (Temp) or else Paths.Is_Link (Path) then
            raise FS.Use_Error;
         end if;
         Files.Write_Raw_File (Temp, Value);
         if not Paths.Replace_File (Temp, Path) then
            raise FS.Use_Error;
         end if;
      end Publish;

      procedure Record_Status (State_Name : String) is
         Message : constant String := State_Name & " uploads" & Totals.Uploaded'Image
           & " downloads" & Totals.Downloaded'Image & " renames" & Totals.Renamed'Image
           & " removals" & Totals.Removed'Image & " conflicts" & Totals.Conflicts'Image;
         Args : Hostkit.String_Vectors.Vector;
         Launched : Boolean := False;
      begin
         if not Locked then
            return;
         end if;
         Publish (Cache & "/sync.status", Ada.Calendar.Formatting.Image (Ada.Calendar.Clock) & " UTC " & Message);
         if Policy.Notify and then State_Name in "Queued" | "Synced" | "Conflict" | "Failed"
           and then (State_Name /= "Synced" or else Totals.Uploaded + Totals.Downloaded
                                    + Totals.Removed + Totals.Renamed + Totals.Folders > 0)
         then
            if FS.Exists ("/usr/bin/notify-send") then
               Args.Append (To_Unbounded_String ("Proton Drive"));
               Args.Append (To_Unbounded_String (Message));
               Launched := Hostkit.Process.Launch ("/usr/bin/notify-send", Args);
            elsif FS.Exists ("/usr/bin/osascript") then
               Args.Append (To_Unbounded_String ("-e"));
               Args.Append (To_Unbounded_String
                 ("display notification """ & Message & """ with title ""Proton Drive"""));
               Launched := Hostkit.Process.Launch ("/usr/bin/osascript", Args);
            end if;
            if not Launched then
               Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "Desktop notification unavailable");
            end if;
         end if;
      exception
         when others =>
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "Could not publish Proton sync status");
      end Record_Status;

      procedure Stop (Message : String) with No_Return is
      begin
         Diagnostic := To_Unbounded_String (Message);
         raise Failed;
      end Stop;

      procedure Check_Pause is
      begin
         if Locked and then Is_Paused (Cache) then
            Record_Status ("Paused");
            if Policy.Watch_Seconds = 0 then
               Stop ("Sync paused. Use --sync-resume with the state directory");
            end if;
            while Is_Paused (Cache) loop
               delay 0.5;
            end loop;
         end if;
      end Check_Pause;

      --  A cursor obtained before a complete listing can validate it again
      --  after restart. Never persist a partial scan or bypass local checks.
      procedure Save_Listing is
         Data : Unbounded_String;
      begin
         if not Save_Queue or else not Complete or else not Can_Reuse
           or else Length (Cursor_ID) = 0 or else Length (Volume) = 0
           or else Totals.Uploaded > 0 or else Totals.Folders > 0
         then
            return;
         end if;
         Data := Volume & ASCII.LF & Cursor_ID & ASCII.LF;
         for Row of Working.Listing loop
            if Length (Data) + Length (Row.Name) + Length (Row.Version) + 2 > 2_097_152 then
               return;
            end if;
            Append (Data, Row.Name & ASCII.LF & Row.Version & ASCII.LF);
         end loop;
         --  Keep the original remote-only format readable. An empty name
         --  separates the optional local index from the remote listing.
         declare
            Original : constant Natural := Length (Data);
         begin
            Append (Data, ASCII.LF & Rules_ID & ASCII.LF);
            for C in Next_Local.Iterate loop
               declare
                  Name : constant String := Local_Index.Key (C);
                  Row : Local_Entry renames Next_Local (C);
               begin
                  Append (Data, Name & ASCII.LF & Row.Stamp & ASCII.LF & Row.Digest & ASCII.LF);
                  if Length (Data) > 2_097_152 then
                     Delete (Data, Original + 1, Length (Data));
                     exit;
                  end if;
               end;
            end loop;
         end;
         declare
            Sealed : constant String := Native.Queue_Listing (Scope, To_String (Data), Opening => False);
         begin
            if Sealed /= "" then
               Publish (Saved_List, Sealed);
            end if;
         end;
      exception
         when others => null;  --  The rescan marker is sufficient for recovery.
      end Save_Listing;

      procedure Restore_Listing is
         Data : Unbounded_String;
         First : Positive := 1;
         function Line return Unbounded_String is
            Last : constant Natural := Index (Data, "" & ASCII.LF, First);
            Start : constant Positive := First;
         begin
            if Last = 0 then
               raise Constraint_Error;
            end if;
            First := Last + 1;
            return Unbounded_Slice (Data, Start, Last - 1);
         end Line;
      begin
         if Paths.Is_Link (Saved_List) or else FS.Kind (Saved_List) /= FS.Ordinary_File
           or else FS.Size (Saved_List) not in 45 .. 2_097_196
         then
            return;
         end if;
         Data := To_Unbounded_String (Native.Queue_Listing (Scope, Files.Read_Raw_File (Saved_List), Opening => True));
         if Length (Data) = 0 then
            return;
         end if;
         Working.Volume := Line;
         Working.Cursor := Line;
         Working.Listing.Clear;
         Working.Local.Clear;
         while First <= Length (Data) loop
            declare
               Name : constant Unbounded_String := Line;
               Version : constant Unbounded_String := Line;
            begin
               if Name = "" then
                  Working.Rules_ID := Version;
                  while First <= Length (Data) loop
                     declare
                        Path : constant String := To_String (Line);
                        Token : constant Unbounded_String := Line;
                        Digest : constant Unbounded_String := Line;
                     begin
                        if Path /= "" and then not Native.Valid_Creation_Path (Path) then
                           raise Constraint_Error;
                        end if;
                        Index_Local (Working.Local, Path, Token, Digest);
                     end;
                  end loop;
                  exit;
               end if;
               Working.Listing.Append (Observation'(Name, Version));
            end;
         end loop;
         Working.Tree := To_Unbounded_String (Scope);
         Working.Reused := 0;
         Restored := True;
      exception
         when others =>
            Working.Cursor := Null_Unbounded_String;
            Working.Listing.Clear;
      end Restore_Listing;

      procedure Check (Status : Proton_Drive.SDK_Status) is
      begin
         if Status = Proton_Drive.SDK_Offline and then Policy.Queue_Offline and then Locked then
            Publish (Queue, "rescan-v1");
            Save_Listing;
            Totals.Deferred := True;
            Stop ("Offline. Tree queued for retry on reconnect");
         elsif Status /= Proton_Drive.SDK_Ok then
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
        (Ada.Strings.Fixed.Index (Name, ".proton-") /= 0 or else
           Ada.Strings.Fixed.Index ("/" & Name & "/", "/backup-remote-index-v1/") /= 0);

      function Excluded (Name : String; Folder : Boolean) return Boolean is
         function Match (Path : String; Directory_Only : Boolean) return Boolean is
            Decision : constant Ignore.Decision := Ignore.Evaluate (Rules, Path, Directory_Only);
         begin
            if Decision.Status /= Ignore.Match_Ok then
               Stop ("Invalid sync path for ignore rules");
            end if;
            return Decision.Result = Ignore.Ignored;
         end Match;
      begin
         if not Skipped.Is_Empty then
            if Skipped.Contains (Name) then
               return True;
            end if;
            for I in Name'Range loop
               if Name (I) = '/' and then Skipped.Contains (Name (Name'First .. I - 1)) then
                  return True;
               end if;
            end loop;
         end if;
         if Rules.Is_Empty then
            return False;
         end if;
         for I in Name'Range loop
            if Name (I) = '/' and then Match (Name (Name'First .. I - 1), True) then
               return True;
            end if;
         end loop;
         return Match (Name, Folder);
      end Excluded;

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
         if Capture then
            Working.Listing.Append (Observation'(To_Unbounded_String (Name), To_Unbounded_String (Version)));
         end if;
         if not Internal (Name)
           and then not Excluded (Name, Version = "" or else Version (Version'First) = '/')
         then
            if Version /= "" and then Version (Version'First) = '/' then
               declare
                  ID : constant String := Version (Version'First + 1 .. Version'Last);
               begin
                  if not Native.Valid_Revision_ID (ID) then
                     Stop ("Invalid Proton folder ID");
                  end if;
                  Add (Name, Directory, False, ID);
               end;
            else
               declare
                  Slash : constant Natural := Ada.Strings.Fixed.Index (Version, "/");
               begin
                  if Slash > 0 then
                     if not Native.Valid_Revision_ID (Version (Slash + 1 .. Version'Last))
                       or else not Native.Valid_Revision_ID (Version (Version'First .. Slash - 1))
                     then
                        Stop ("Invalid observed Proton link or revision");
                     end if;
                     Add (Name, Regular, False, Version (Version'First .. Slash - 1));
                  else
                     Add (Name, (if Version = "" then Directory else Regular), False, Version);
                  end if;
               end;
            end if;
         end if;
      end Observe;

      --  Events only identify directories to relist. Include the old side of
      --  moves and publish the new snapshot only after every listing succeeds.
      function Refresh_Subtree return Boolean is
         package Indexes is new Ada.Containers.Indefinite_Ordered_Maps (String, Observation);
         By_ID : Indexes.Map;
         Targets : Scopes.Set := Working.Uploaded_Parents;
         Refresh_Root : constant Boolean := Targets.Contains ("");
         Known_Folders : Scopes.Set;
         Consistent : Boolean := True;
         Parent : Unbounded_String;
         Updated : Observations.Vector;
         procedure Collect_Root (Name, Version : String) is
            Slash : constant Natural := Ada.Strings.Fixed.Index (Version, "/");
            ID : constant String := Version (Slash + 1 .. Version'Last);
         begin
            if Slash = 0 or else not Native.Valid_Revision_ID (ID)
              or else Ada.Strings.Fixed.Index (Name, "/") /= 0
              or else not Native.Valid_Creation_Path (Remote & "/" & Name)
            then
               Consistent := False;
            elsif By_ID.Contains (ID) then
               if By_ID (ID).Name /= Name or else (Slash = Version'First) /= Known_Folders.Contains (ID) then
                  Consistent := False;
               end if;
               Known_Folders.Exclude (ID);
            elsif Slash = Version'First then
               --  A newly observed folder needs its own recursive listing.
               Targets.Include (Name);
            end if;
            Updated.Append (Observation'(To_Unbounded_String (Name), To_Unbounded_String (Version)));
         end Collect_Root;

         procedure Collect (Name, Version : String) is
         begin
            Updated.Append (Observation'(Parent & "/" & Name, To_Unbounded_String (Version)));
         end Collect;

         function Covered (Name : String) return Boolean is
           (for some I in Name'Range => Name (I) = '/' and then Targets.Contains (Name (Name'First .. I - 1)));
         Requests : Natural := 0;
      begin
         if (Changes.Is_Empty and then Targets.Is_Empty)
           or else Volume /= Working.Volume or else Length (Cursor_ID) = 0
         then
            return False;
         end if;
         for Row of Working.Listing loop
            declare
               Value : constant String := To_String (Row.Version);
               Slash : constant Natural := Ada.Strings.Fixed.Index (Value, "/");
               ID : constant String := Value (Slash + 1 .. Value'Last);
            begin
               if Slash = 0 or else ID = "" or else By_ID.Contains (ID) then
                  return False;
               end if;
               By_ID.Insert (ID, Row);
               if Refresh_Root and then Slash = Value'First and then Index (Row.Name, "/") = 0 then
                  Known_Folders.Include (ID);
               end if;
            end;
         end loop;
         for Change of Changes loop
            declare
               Folder : constant String := To_String (Change.Parent_ID);
               ID : constant String := To_String (Change.Link_ID);
            begin
               if not By_ID.Contains (Folder) or else By_ID (Folder).Version /= "/" & Folder
                 or else By_ID.Contains (ID) = Change.Created or else ID = Folder
               then
                  return False;
               end if;
               Targets.Include (To_String (By_ID (Folder).Name));
               if not Change.Created then
                  declare
                     Old : constant String := To_String (By_ID (ID).Name);
                     Slash : constant Natural := Ada.Strings.Fixed.Index (Old, "/", Ada.Strings.Backward);
                  begin
                     if Slash = 0 then
                        return False;
                     end if;
                     Targets.Include (Old (Old'First .. Slash - 1));
                  end;
               end if;
            end;
         end loop;
         if Refresh_Root then
            Targets.Delete ("");
            Requests := 1;
            if Transfer (Session, Remote, "", Native.List_Children, Diagnostic,
                         Tree => Identity'Access,
                         Observe => Collect_Root'Access) /= Proton_Drive.SDK_Ok
              or else not Consistent or else not Known_Folders.Is_Empty
            then
               return False;
            end if;
         end if;
         for Target of Targets loop
            if not Covered (Target) then
               Requests := Requests + 1;
               if Requests > 256 then
                  return False;
               end if;
               Parent := To_Unbounded_String (Target);
               if Transfer (Session, Remote & "/" & Target, "", Native.Read_Only, Diagnostic,
                            Tree => Identity'Access,
                            Observe => Collect'Access) /= Proton_Drive.SDK_Ok
               then
                  return False;
               end if;
            end if;
         end loop;
         for Row of Working.Listing loop
            if not (Refresh_Root and then Index (Row.Name, "/") = 0) and then not Covered (To_String (Row.Name)) then
               Updated.Append (Row);
            end if;
         end loop;
         Working.Listing.Move (Updated);
         return True;
      end Refresh_Subtree;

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
         Token : constant Unbounded_String := (if Can_Reuse then Stamp (Current) else Null_Unbounded_String);

         procedure Inspect (Name : String) is
            Path : constant String := Base & "/" & Name;
         begin
            if Paths.Is_Link (Path) or else FS.Kind (Path) = FS.Special_File then
               if not Policy.Skip_Special then
                  Stop ("Sync tree contains a link or special file");
               end if;
               Skipped.Include (Name);
               Note ("Skip link or special file",
                     (if Native.Valid_Creation_Path (Name) then Name else "(invalid name)"));
            elsif FS.Kind (Path) = FS.Directory then
               Add (Name, Directory, True);
               Scan (Name);
            elsif Sensitive (Path) then
               Stop ("Keep credentials and session files outside the sync tree");
            else
               Add (Name, Regular, True);
               if Can_Reuse then
                  Index_Local (Next_Local, Name, Null_Unbounded_String);
               end if;
            end if;
         end Inspect;
      begin
         if Can_Reuse then
            Index_Local (Next_Local, Relative, Token);
         end if;
         if Policy.Watch_Seconds > 0 and then Monitors.Last_Index < Monitor_Limit then
            declare
               Monitor : Hostkit.Watch.Watch_State;
            begin
               Hostkit.Watch.Watch_Path (Monitor, Current);
               if Hostkit.Watch.Is_Active (Monitor) then
                  Monitors.Append (Monitor);
               end if;
            end;
         end if;
         if Reuse_Local and then Length (Token) > 0 and then Working.Local.Contains (Relative)
           and then Working.Local (Relative).Stamp = Token and then Working.Local (Relative).Digest = ""
         then
            for Child of Working.Local (Relative).Children loop
               Inspect (To_String (Child));
            end loop;
            if Stamp (Current) /= Token then
               Stop ("Local directory changed during sync. Retry the scan");
            end if;
            Totals.Reused_Directories := Totals.Reused_Directories + 1;
            return;
         end if;
         FS.Start_Search (Search, Current, "*");
         while FS.More_Entries (Search) loop
            FS.Get_Next_Entry (Search, D);
            declare
               Leaf : constant String := FS.Simple_Name (D);
               Name : constant String := (if Relative = "" then Leaf else Relative & "/" & Leaf);
            begin
               if Leaf not in "." | ".." and then not Internal (Leaf)
                 and then not Excluded (Name, FS.Kind (D) = FS.Directory)
               then
                  Inspect (Name);
               end if;
            end;
         end loop;
         FS.End_Search (Search);
         if Can_Reuse and then Stamp (Current) /= Token then
            Next_Local (Relative).Stamp := Null_Unbounded_String;
         end if;
      exception
         when others =>
            FS.End_Search (Search);
            raise;
      end Scan;

      function Record_For (Name : String) return String is
        (Cache & "/" & Crypto.Digest_SHA256_Hex (Scope & Name));

      procedure Check_Parents (Name : String) is
      begin
         if Paths.Is_Link (Base) or else Paths.Is_Link (Cache) then
            Stop ("Sync directory was replaced");
         end if;
         for I in Name'Range loop
            if Name (I) = '/' and then Paths.Is_Link (Base & "/" & Name (Name'First .. I - 1)) then
               Stop ("Local sync parent was replaced");
            end if;
         end loop;
      end Check_Parents;

      procedure Prepare (Name : String; P : in out Pair) is
         Path : constant String := Base & "/" & Name;
         Record_Path : constant String := Record_For (Name);
         Previous, Prior_ID, Digest : Unbounded_String;
         Source : Native.Archive_State := Native.No_Archive;
      begin
         Check_Parents (Name);
         if P.Here = Directory or else P.There = Directory then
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
              or else (FS.Size (Path) > 0 and then Native.Upload_Block_Size (FS.Size (Path)) = 0)
            then
               Stop ("Unsupported local file or size at " & Name);
            end if;
            declare
               Token : constant Unbounded_String := (if Can_Reuse then Stamp (Path) else Null_Unbounded_String);
            begin
               --  A cached digest can only confirm an already paired, unchanged
               --  revision. Always hash before any potential transfer or conflict.
               if Reuse_Local and then Length (Token) > 0 and then Length (Previous) = 64
                 and then P.There = Regular and then Prior_ID = P.Version
                 and then Working.Local.Contains (Name) and then Working.Local (Name).Stamp = Token
                 and then Working.Local (Name).Digest = Previous
               then
                  Digest := Previous;
                  Totals.Reused_Digests := Totals.Reused_Digests + 1;
               else
                  Digest := To_Unbounded_String (Crypto.Digest_File_SHA256_Hex (Path));
               end if;
               if Can_Reuse then
                  Next_Local (Name).Stamp := Token;
                  Next_Local (Name).Digest := Digest;
               end if;
            end;
            if Length (Digest) /= 64 or else Native.Inspect_Archive (Path) /= Source then
               Stop ("Cannot read stable local file " & Name);
            end if;
         end if;
         P.Previous := Previous;
         P.Prior_ID := Prior_ID;
         P.Digest := Digest;
         P.Source := Source;
      end Prepare;

      --  Keep only operation fingerprints on disk. A matching fresh scan
      --  supplies paths, revision guards and source identities on retry.
      procedure Plan_Transfers is
         Previous : Keys.Set;
         Data : Unbounded_String;
         function Intent (Name : String; P : Pair) return String is
            Op : constant Character :=
              (if P.Here = Regular and then P.There = Absent and then Length (P.Previous) = 0 then 'U'
               elsif P.There = Regular and then P.Here = Absent and then Length (P.Previous) = 0 and then Two_Way
               then 'D'
               elsif P.Here = Regular and then P.There = Regular then
                 (if P.Version = P.Prior_ID then (if P.Digest = P.Previous then '-' else 'U')
                  elsif Two_Way and then P.Digest = P.Previous then 'D' else 'V')
               else '-');
         begin
            return (if P.Moved or else Op = '-' then "" else Op & Crypto.Digest_SHA256_Hex
                      (Scope & Name & ASCII.NUL & To_String (P.Digest) & ASCII.NUL & To_String (P.Version)));
         end Intent;
      begin
         if not Paths.Entry_Is_Absent (Journal) then
            if Paths.Is_Link (Journal) or else FS.Kind (Journal) /= FS.Ordinary_File
              or else FS.Size (Journal) > 66_000_000 or else FS.Size (Journal) mod 66 /= 0
            then
               Stop ("Invalid transfer queue");
            end if;
            declare
               Saved : constant String := Files.Read_Raw_File (Journal);
            begin
               for I in 1 .. Saved'Length / 66 loop
                  declare
                     Row : constant String := Saved (I * 66 - 65 .. I * 66 - 1);
                  begin
                     if Row (Row'First) not in 'U' | 'D' | 'V' or else Saved (I * 66) /= ASCII.LF
                       or else not Native.Valid_Revision_ID (Row)
                     then
                        Stop ("Invalid transfer queue entry");
                     end if;
                     Previous.Include (Row);
                  end;
               end loop;
            end;
         end if;
         for C in Items.Iterate loop
            declare
               Key : constant String := Intent (Entries.Key (C), Entries.Element (C));
            begin
               if Key /= "" then
                  Items (C).Pending := Previous.Contains (Key);
                  Append (Data, Key & ASCII.LF);
               end if;
            end;
         end loop;
         if Length (Data) > 66_000_000 then
            Stop ("Too many queued transfers");
         elsif Length (Data) > 0 then
            Publish (Journal, To_String (Data));
         elsif not Paths.Entry_Is_Absent (Journal) then
            FS.Delete_File (Journal);
         end if;
      end Plan_Transfers;

      function Folder_Key (Name : String) return String is
         ID : constant Hostkit.Metadata.Entry_Identity := Hostkit.Metadata.Entry_Identity_Of (Base & "/" & Name);
      begin
         return (if ID.Available then Crypto.Digest_SHA256_Hex
                   (ID.Volume'Image & ID.File_Number'Image & ID.Generation_High'Image & ID.Generation_Low'Image)
                 else "");
      end Folder_Key;

      --  Match both directory identities, then require an unchanged, complete
      --  subtree. An ambiguous move falls back to ordinary file reconciliation.
      procedure Detect_Folders is
         package Names is new Ada.Containers.Indefinite_Ordered_Maps (String, String);
         Fresh : Names.Map;

         function Children (Name : String) return Natural is
            C : Entries.Cursor := Items.Ceiling (Name & "/");
            Count : Natural := 0;
         begin
            while Entries.Has_Element (C) and then Ada.Strings.Fixed.Index (Entries.Key (C), Name & "/") = 1 loop
               Count := Count + 1;
               Entries.Next (C);
            end loop;
            return Count;
         end Children;

         function Stable_Parent (Name : String) return Boolean is
            Slash : constant Natural := Ada.Strings.Fixed.Index (Name, "/", Ada.Strings.Backward);
         begin
            if Slash = 0 then
               return True;
            end if;
            declare
               Parent : constant String := Name (Name'First .. Slash - 1);
            begin
               return Items.Contains (Parent) and then Items (Parent).Here = Directory
                 and then Items (Parent).There = Directory and then not Items (Parent).Moved;
            end;
         end Stable_Parent;

         procedure Match (From, Into : String; Local : Boolean; Key, ID : String) is
            function Paired (Prior, Next : String) return Boolean is
               Old : constant Pair := Items.Element (Prior);
               New_Item : constant Pair := Items.Element (Next);
               Here : constant Pair := (if Local then New_Item else Old);
               There : constant Pair := (if Local then Old else New_Item);
            begin
               if Old.Moved or else New_Item.Moved or else Here.There /= Absent or else There.Here /= Absent
                 or else Here.Here /= There.There or else Length (New_Item.Previous) > 0
                 or else not Paths.Entry_Is_Absent (Record_For (Next) & ".pair")
               then
                  return False;
               elsif Here.Here = Directory then
                  return True;
               end if;
               return Here.Digest = Old.Previous and then There.Version = Old.Prior_ID
                 and then Paths.Entry_Is_Absent (Base & "/" & (if Local then Next else Prior) & ".proton-upload")
                 and then Native.Inspect_Archive (Base & "/" & (if Local then Next else Prior)) = Here.Source;
            end Paired;

            C : Entries.Cursor;
            Origin : constant String := Base & "/" & From;
            Target : constant String := Base & "/" & Into;
         begin
            if Into = "" or else Within (Origin, Target) or else Within (Target, Origin)
              or else not Stable_Parent (From) or else not Stable_Parent (Into)
              or else Children (From) /= Children (Into) or else not Paired (From, Into)
            then
               return;
            end if;
            C := Items.Ceiling (From & "/");
            while Entries.Has_Element (C) and then Ada.Strings.Fixed.Index (Entries.Key (C), From & "/") = 1 loop
               declare
                  Prior : constant String := Entries.Key (C);
                  Next : constant String := Into & Prior (Prior'First + From'Length .. Prior'Last);
               begin
                  if not Items.Contains (Next) or else not Paired (Prior, Next) then
                     return;
                  end if;
               end;
               Entries.Next (C);
            end loop;
            Check_Parents (From);
            Check_Parents (Into);
            Note ((if Local then "Move remote folder" else "Move local folder"), From & " -> " & Into);
            if not Preview then
               if Local then
                  if not Paths.Entry_Is_Absent (Origin) or else Folder_Key (Into) /= Key then
                     Stop ("Local folder changed during sync");
                  end if;
                  Check (Transfer (Session, Remote & "/" & From, Remote & "/" & Into, Native.Move_Folder,
                                   Diagnostic, Revision_ID => ID, Tree => Identity'Access));
               elsif Folder_Key (From) /= Key or else not Paths.Move_Exclusive (Origin, Target) then
                  Stop ("Cannot rename local folder " & From);
               end if;
            end if;
            C := Items.Find (From);
            loop
               declare
                  Prior : constant String := Entries.Key (C);
                  Next : constant String := Into & Prior (Prior'First + From'Length .. Prior'Last);
                  Source : constant String := Record_For (Prior);
               begin
                  if not Preview then
                     declare
                        procedure Migrate (Ext : String) is
                        begin
                           if not Paths.Entry_Is_Absent (Source & Ext)
                             and then not Paths.Move_Exclusive (Source & Ext, Record_For (Next) & Ext)
                           then
                              Stop ("Cannot update folder history for " & Prior);
                           end if;
                        end Migrate;
                     begin
                        Migrate ("");
                        Migrate (".pair");
                     end;
                     if not Paths.Entry_Is_Absent (Source & ".folder") then
                        FS.Delete_File (Source & ".folder");
                     end if;
                  end if;
                  Items (Prior).Moved := True;
                  Items (Next).Moved := True;
                  if Prior = From then
                     C := Items.Ceiling (From & "/");
                  else
                     Entries.Next (C);
                  end if;
               end;
               exit when not Entries.Has_Element (C) or else Ada.Strings.Fixed.Index (Entries.Key (C), From & "/") /= 1;
            end loop;
            Totals.Renamed := Totals.Renamed + 1;
         end Match;
      begin
         for C in Items.Iterate loop
            declare
               Name : constant String := Entries.Key (C);
               P : constant Pair := Entries.Element (C);
               Marker : constant String := Record_For (Name) & ".pair";
            begin
               if P.Here = Directory and then P.There = Directory and then not Preview
                 and then Length (P.Version) > 0
               then
                  declare
                     Key : constant String := Folder_Key (Name);
                     Value : constant String := Key & To_String (P.Version);
                  begin
                     if Key /= "" and then (Paths.Entry_Is_Absent (Marker) or else
                       (not Paths.Is_Link (Marker) and then FS.Size (Marker) <= 576
                        and then Files.Read_Raw_File (Marker) /= Value))
                     then
                        Publish (Marker, Value);
                     end if;
                  end;
               elsif (P.Here = Directory and then P.There = Absent)
                 or else (P.There = Directory and then P.Here = Absent)
               then
                  declare
                     Token : constant String := (if P.Here = Directory then "L" & Folder_Key (Name)
                                                else "R" & To_String (P.Version));
                  begin
                     if Token'Length > 1 and then Paths.Entry_Is_Absent (Marker) then
                        Fresh.Include (Token, (if Fresh.Contains (Token) then "" else Name));
                     end if;
                  end;
               end if;
            end;
         end loop;
         for C in Items.Iterate loop
            declare
               From : constant String := Entries.Key (C);
               P : constant Pair := Entries.Element (C);
               Marker : constant String := Record_For (From) & ".pair";
               Local : constant Boolean := P.Here = Absent;
            begin
               if not P.Moved and then (Local or else Two_Way)
                 and then ((Local and then P.There = Directory) or else (P.Here = Directory and then P.There = Absent))
                 and then not Paths.Entry_Is_Absent (Marker) and then not Paths.Is_Link (Marker)
                 and then FS.Kind (Marker) = FS.Ordinary_File and then FS.Size (Marker) in 65 .. 576
               then
                  declare
                     Value : constant String := Files.Read_Raw_File (Marker);
                     Key : constant String := Value (1 .. 64);
                     ID : constant String := Value (65 .. Value'Last);
                     Token : constant String := (if Local then "L" & Key else "R" & ID);
                  begin
                     if Fresh.Contains (Token) and then (if Local then P.Version = ID else Folder_Key (From) = Key) then
                        Match (From, Fresh.Element (Token), Local, Key, ID);
                     end if;
                  end;
               end if;
            end;
         end loop;
      end Detect_Folders;

      procedure Detect_Moves is
         package Names is new Ada.Containers.Indefinite_Ordered_Maps (String, String);
         Old, Fresh : Names.Map;
         procedure Index (Map : in out Names.Map; ID, Name : String) is
         begin
            --  Never guess between duplicate files.
            if Map.Contains (ID) then
               Map.Replace (ID, "");
            else
               Map.Insert (ID, Name);
            end if;
         end Index;
      begin
         for Cursor in Items.Iterate loop
            declare
               Name : constant String := Entries.Key (Cursor);
               P : constant Pair := Entries.Element (Cursor);
            begin
               if P.Moved then
                  null;
               elsif P.Here = Absent and then P.There = Regular then
                  if P.Version = P.Prior_ID then
                     Index (Old, "L" & To_String (P.Previous), Name);
                  elsif Two_Way and then Length (P.Prior_ID) = 0 then
                     Index (Fresh, "R" & To_String (P.Version), Name);
                  end if;
               elsif P.Here = Regular and then P.There = Absent then
                  if Two_Way and then P.Previous = P.Digest then
                     Index (Old, "R" & To_String (P.Prior_ID), Name);
                  elsif Length (P.Prior_ID) = 0 then
                     Index (Fresh, "L" & To_String (P.Digest), Name);
                  end if;
               end if;
            end;
         end loop;
         for Cursor in Old.Iterate loop
            declare
               ID : constant String := Names.Key (Cursor);
               From : constant String := Names.Element (Cursor);
               Into : constant String := (if Fresh.Contains (ID) then Fresh.Element (ID) else "");
            begin
               if From /= "" and then Into /= "" then
                  declare
                     Local : constant Boolean := ID (ID'First) = 'L';
                     Origin : constant String := Base & "/" & From;
                     Target : constant String := Base & "/" & Into;
                     Before : constant Pair := Items.Element (From);
                     After : constant Pair := Items.Element (Into);
                  begin
                     Note ((if Local then "Move remote" else "Move local"), From & " -> " & Into);
                     if not Preview then
                        Check_Parents (From);
                        Check_Parents (Into);
                        if Local then
                           if not Paths.Entry_Is_Absent (Origin) or else Native.Inspect_Archive (Target) /= After.Source
                           then
                              Stop ("Local rename changed during sync");
                           end if;
                           Check (Transfer (Session, Remote & "/" & From, Remote & "/" & Into, Native.Move_File,
                                            Diagnostic, Tree => Identity'Access,
                                            Revision_ID => To_String (Before.Prior_ID)));
                        elsif Native.Inspect_Archive (Origin) /= Before.Source
                          or else not Paths.Move_Exclusive (Origin, Target)
                        then
                           Stop ("Cannot rename local file " & From);
                        end if;
                        if not Paths.Move_Exclusive (Record_For (From), Record_For (Into)) then
                           Stop ("Cannot update rename history for " & From);
                        end if;
                     end if;
                     Items (From).Moved := True;
                     Items (Into).Moved := True;
                     Totals.Renamed := Totals.Renamed + 1;
                  end;
               end if;
            end;
         end loop;
      end Detect_Moves;

      procedure Process (Name : String; P : Pair; Finalize : Boolean := False) is
         Path : constant String := Base & "/" & Name;
         Target : constant String := Remote & "/" & Name;
         Record_Path : constant String := Record_For (Name);
         Version : constant String := To_String (P.Version);
         Previous : constant Unbounded_String := P.Previous;
         Prior_ID : constant Unbounded_String := P.Prior_ID;
         Digest : Unbounded_String := P.Digest;
         Source : constant Native.Archive_State := P.Source;
         Info : aliased Native.Transfer_Report;
         Status : Proton_Drive.SDK_Status;
         package RT renames Ada.Real_Time;
         use type RT.Time;
         Started, Updated : RT.Time := RT.Clock;
         Direction : Unbounded_String;

         procedure Advance (Bytes : FS.File_Size; Blocks, Count : Natural) is
            Now : constant RT.Time := RT.Clock;
            Seconds : constant Duration := Duration'Max (0.001, RT.To_Duration (Now - Started));
         begin
            if Blocks = 0 or else Blocks = Count or else RT.To_Duration (Now - Updated) >= 0.5 then
               Record_Status (To_String (Direction) & " blocks" & Blocks'Image & " of" & Count'Image
                              & " bytes" & Bytes'Image & " KiB/s" &
                              Long_Long_Integer (Long_Float (Bytes) / 1024.0 / Long_Float (Seconds))'Image);
               Updated := Now;
            end if;
            if Policy.Watch_Seconds > 0 then
               Check_Pause;
            end if;
         end Advance;

         procedure Start_Transfer (Verb : String) is
         begin
            Started := RT.Clock;
            Direction := To_Unbounded_String (Verb);
            Record_Status (Verb);
         end Start_Transfer;

         procedure Remember (ID : String) is
            Temp : constant String := Record_Path & ".new";
         begin
            if Preview or else (Prior_ID = ID and then Previous = Digest) then
               return;
            end if;
            if Length (Digest) /= 64 or else not Native.Valid_Revision_ID (ID)
              or else not Clear_Leftover (Temp)
            then
               Stop ("Cannot record sync state for " & Name);
            end if;
            Files.Write_Raw_File (Temp, To_String (Digest) & " " & ID);
            if not Paths.Replace_File (Temp, Record_Path) then
               Stop ("Cannot publish sync state for " & Name);
            end if;
         end Remember;

         --  A new event may arrive after our next poll. Relist each changed
         --  parent even if the cursor is unchanged. The empty path means root.
         procedure Refresh_Parent is
            Slash : constant Natural := Ada.Strings.Fixed.Index (Name, "/", Ada.Strings.Backward);
         begin
            if Snapshot /= null and then Can_Reuse and then not Full_Refresh then
               Working.Uploaded_Parents.Include (if Slash = 0 then "" else Name (Name'First .. Slash - 1));
               Full_Refresh := Natural (Working.Uploaded_Parents.Length) > 256;
            end if;
         end Refresh_Parent;

         procedure Push is
         begin
            Note ("Upload", Name);
            if not Preview then
               Start_Transfer ("Uploading");
               Check (Transfer (Session, Target, Path, Native.Sync_File, Diagnostic,
                                Tree => Identity'Access,
                                Resume => Resumable, Revision_ID => Version, Require_Missing => Version = "",
                                Report => Info'Access, Source => Source, Progress => Advance'Access));
               Remember (To_String (Info.Revision_ID));
               Refresh_Parent;
            end if;
            Totals.Uploaded := Totals.Uploaded + 1;
         end Push;

         function Handle_Empty_Folder return Boolean is
            Marker : constant String := Record_Path & ".folder";
            Child : constant Entries.Cursor := Items.Ceiling (Name & "/");
            Empty : constant Boolean := not Entries.Has_Element (Child)
              or else Ada.Strings.Fixed.Index (Entries.Key (Child), Name & "/") /= 1;
            Known : constant Boolean := not Paths.Entry_Is_Absent (Marker);
         begin
            if Known and then (Paths.Is_Link (Marker) or else FS.Kind (Marker) /= FS.Ordinary_File
                               or else FS.Size (Marker) not in 1 .. 512)
            then
               Stop ("Invalid folder state for " & Name);
            end if;
            if not Rules.Is_Empty then
               --  A filtered tree cannot establish that the folder is empty.
               return False;
            elsif P.Here = Directory and then P.There = Directory and then Version /= "" then
               if not Preview and then (not Known or else Files.Read_Raw_File (Marker) /= Version) then
                  Publish (Marker, Version);
               end if;
               return True;
            elsif Known and then Policy.Propagate_Deletes
              and then (P.Here = Absent or else P.There = Absent)
            then
               if not Empty and then not Finalize then
                  if P.Here = Absent and then Files.Read_Raw_File (Marker) /= Version then
                     Stop ("Folder changed before deletion at " & Name);
                  end if;
                  declare
                     C : Entries.Cursor := Child;
                  begin
                     while Entries.Has_Element (C)
                       and then Ada.Strings.Fixed.Index (Entries.Key (C), Name & "/") = 1
                     loop
                        declare
                           Row : constant Pair := Entries.Element (C);
                        begin
                           if (Row.There = Regular and then Row.Version /= Row.Prior_ID)
                             or else (Row.Here = Regular and then Row.Digest /= Row.Previous)
                             or else ((Row.There = Directory or else Row.Here = Directory)
                                      and then Paths.Entry_Is_Absent (Record_For (Entries.Key (C)) & ".folder"))
                           then
                              Stop ("Unpaired or changed item in deleted folder " & Name);
                           end if;
                        end;
                        Entries.Next (C);
                     end loop;
                  end;
                  Remove_Folders.Include (Name);
                  return True;
               end if;
               if P.Here = Absent then
                  if Files.Read_Raw_File (Marker) /= Version or else not Paths.Entry_Is_Absent (Path) then
                     Conflict (Name);
                     return True;
                  end if;
                  Note ("Trash empty remote folder", Name);
                  if not Preview then
                     Check (Transfer (Session, Target, "", Native.Trash_Empty_Folder, Diagnostic,
                                      Tree => Identity'Access,
                                      Revision_ID => Version, Report => Info'Access));
                     Note ("Trash link ID", To_String (Info.Link_ID));
                  end if;
               else
                  Note ("Remove empty local folder", Name);
                  if not Preview then
                     if Paths.Is_Link (Path) then
                        Stop ("Local folder was replaced");
                     end if;
                     FS.Delete_Directory (Path);
                  end if;
               end if;
               if not Preview then
                  FS.Delete_File (Marker);
               end if;
               Totals.Removed := Totals.Removed + 1;
               return True;
            elsif Known and then not Preview then
               FS.Delete_File (Marker);
            end if;
            return False;
         end Handle_Empty_Folder;

         --  A previous revision can recur. Keep every recovery copy without
         --  replacing a prior file or following a link in the state directory.
         function Recovery_Path (Stem : String) return String is
         begin
            if Paths.Entry_Is_Absent (Stem) then
               return Stem;
            end if;
            for I in 1 .. 10_000 loop
               declare
                  Next : constant String := Stem & "." & Ada.Strings.Fixed.Trim (I'Image, Ada.Strings.Both);
               begin
                  if Paths.Entry_Is_Absent (Next) then
                     return Next;
                  end if;
               end;
            end loop;
            Stop ("Review retained Proton recovery copies for " & Name);
         end Recovery_Path;

         procedure Pull (Preserve : Boolean := False) is
            Incoming : constant String := Record_Path & ".incoming";
            Old : constant String :=
              (if Preserve then Path & ".proton-conflict-" & Slice (Digest, 1, 12)
               else Recovery_Path (Record_Path & ".previous-" & To_String (Digest)));
         begin
            Note ("Download", Name);
            if Preserve then
               Note ("Keep local copy", Old);
               if not Paths.Entry_Is_Absent (Old) then
                  Conflict (Name);
                  return;
               end if;
            end if;
            if not Preview then
               if not Paths.Entry_Is_Absent (Incoming) then
                  if Paths.Is_Link (Incoming) or else FS.Kind (Incoming) /= FS.Ordinary_File
                    or else not Paths.Move_Exclusive (Incoming, Recovery_Path (Incoming & ".retained"))
                  then
                     Stop ("Cannot preserve staged download for " & Name);
                  end if;
               end if;
               Start_Transfer ("Downloading");
               Check (Transfer (Session, Target, Incoming, Native.Read_Only, Diagnostic,
                                Tree => Identity'Access,
                                Resume => Resumable, Revision_ID => Version, Report => Info'Access,
                                Progress => Advance'Access));
               Digest := To_Unbounded_String (Crypto.Digest_File_SHA256_Hex (Incoming));
               if Length (Digest) /= 64 or else Info.Revision_ID /= Version then
                  Stop ("Cannot validate staged download for " & Name);
               end if;
               Check_Parents (Name);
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
         Check_Pause;
         if P.Moved then
            return;
         elsif P.Here /= Absent and then P.There /= Absent and then P.Here /= P.There then
            Stop ("File and folder conflict at " & Name);
         end if;
         Check_Parents (Name);
         if P.Here = Directory or else P.There = Directory then
            if Handle_Empty_Folder then
               return;
            elsif P.There = Absent then
               Note ("Create remote folder", Name);
               if not Preview then
                  Check (Transfer (Session, Target, "", Native.Make_Path, Diagnostic, Tree => Identity'Access));
                  Refresh_Parent;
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
         if P.Here = Absent then
            if Length (Previous) = 0 then
               Pull;
            elsif Policy.Propagate_Deletes and then Prior_ID = Version and then Paths.Entry_Is_Absent (Path) then
               Note ("Trash remote file", Name);
               if not Preview then
                  Check (Transfer (Session, Target, "", Native.Trash_File, Diagnostic,
                                   Tree => Identity'Access,
                                   Revision_ID => Version, Report => Info'Access));
                  Note ("Trash link ID", To_String (Info.Link_ID));
                  FS.Delete_File (Record_Path);
               end if;
               Totals.Removed := Totals.Removed + 1;
            else
               Conflict (Name);
            end if;
         elsif P.There = Absent then
            if Policy.Propagate_Deletes and then Digest = Previous then
               Note ("Retain deleted file in state directory", Name);
               if not Preview then
                  if Native.Inspect_Archive (Path) /= Source
                    or else not Paths.Move_Exclusive
                      (Path, Recovery_Path (Record_Path & ".deleted-" & To_String (Digest)))
                  then
                     Stop ("Cannot preserve deleted file " & Name);
                  end if;
                  FS.Delete_File (Record_Path);
               end if;
               Totals.Removed := Totals.Removed + 1;
            elsif Length (Previous) > 0 then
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
                                Tree => Identity'Access,
                                Revision_ID => Version, Source => Source);
            if Status = Proton_Drive.SDK_Ok then
               --  The listing may already contain the result of a lost commit reply.
               --  Never finish a draft merely because its local bytes match.
               if Resumable and then not Preview and then not Paths.Entry_Is_Absent (Path & ".proton-upload") then
                  Check (Transfer (Session, Target, Path, Native.Confirm_Upload, Diagnostic,
                                   Tree => Identity'Access,
                                   Report => Info'Access, Source => Source));
                  if Info.Revision_ID /= Version or else Info.Checkpoint_Retained then
                     Stop ("Cannot confirm the active upload checkpoint for " & Name);
                  end if;
               end if;
               Remember (Version);
               Totals.Unchanged := Totals.Unchanged + 1;
            elsif Status = Proton_Drive.SDK_Content_Mismatch then
               declare
                  Choice : Resolution := Policy.Resolve;
               begin
                  if Choice = Ask and then not Preview then
                     Ada.Text_IO.Put ("Conflict " & Name & "  [l]ocal  [r]emote  [b]oth  [s]kip > ");
                     Ada.Text_IO.Flush;
                     if not Ada.Text_IO.End_Of_File then
                        declare
                           Answer : constant String := Ada.Text_IO.Get_Line;
                        begin
                           Choice := (if Answer in "l" | "L" then Prefer_Local
                                      elsif Answer in "r" | "R" then Prefer_Remote
                                      elsif Answer in "b" | "B" then Keep_Both else Report_Conflict);
                        end;
                     end if;
                  end if;
                  case Choice is
                     when Prefer_Local => Push;
                     when Prefer_Remote => Pull;
                     when Keep_Both => Pull (Preserve => True);
                     when Report_Conflict | Ask => Conflict (Name);
                  end case;
               end;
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
      Locked := not Preview;
      if Policy.Watch_Seconds > 0 then
         declare
            Value : constant String := Ada.Environment_Variables.Value ("BACKUP_PROTON_WATCH_LIMIT", "512");
         begin
            if Value'Length not in 1 .. 5 or else (for some C of Value => C not in '0' .. '9')
              or else Natural'Value (Value) > 65_536
            then
               Stop ("BACKUP_PROTON_WATCH_LIMIT must be a number from 0 to 65536");
            end if;
            Monitor_Limit := Natural'Value (Value);
         end;
      end if;
      Check_Pause;
      if (not Two_Way and then (Policy.Propagate_Deletes or else Policy.Resolve in Prefer_Remote | Ask | Keep_Both))
        or else Policy.Watch_Seconds > 86_400
      then
         Stop ("Remote preference and deletion propagation require two-way sync");
      end if;
      if Length (Policy.Ignore_File) > 0 then
         declare
            File : constant String := To_String (Policy.Ignore_File);
         begin
            if Paths.Is_Link (File) or else not FS.Exists (File) or else FS.Kind (File) /= FS.Ordinary_File
              or else FS.Size (File) > 1_048_576 or else Within (Base, Paths.Canonical_Path (File))
            then
               Stop ("Use a valid sync ignore file outside the local tree");
            end if;
            declare
               Text : constant String := Files.Read_Raw_File (File);
            begin
               if Ignore.Parse_Text (File, Text, Rules, Problems) /= Ignore.Parse_Ok then
                  Stop ("Use a valid sync ignore file outside the local tree");
               end if;
               Rules_ID := To_Unbounded_String (Crypto.Digest_SHA256_Hex (Text));
            end;
         end;
      end if;
      --  A cursor belongs to one volume. A failed poll, a changed volume,
      --  or a periodic refresh always forces a new listing.
      Identity.Depth := 1 + Ada.Strings.Fixed.Count (Remote, "/");
      Bound := not Paths.Entry_Is_Absent (Binding);
      if Bound then
         if Paths.Is_Link (Binding) or else FS.Kind (Binding) /= FS.Ordinary_File or else FS.Size (Binding) /= 128 then
            Stop ("Invalid Proton sync identity. Preserve state and use a new state directory");
         end if;
         declare
            Text : constant String := Files.Read_Raw_File (Binding);
         begin
            if (for some C of Text => C not in 'a' .. 'f' | 'A' .. 'F' | '0' .. '9') then
               Stop ("Invalid Proton sync identity");
            end if;
            Identity.Owner := To_Unbounded_String (Text (1 .. 64));
            Identity.Folder := To_Unbounded_String (Text (65 .. 128));
         end;
      end if;
      if Bound and then Can_Reuse and then Save_Queue and then not Paths.Entry_Is_Absent (Queue)
        and then not Paths.Entry_Is_Absent (Saved_List)
      then
         Restore_Listing;
      end if;
      if Bound and then Can_Reuse and then Working.Tree = Scope and then Length (Working.Cursor) > 0
        and then Working.Reused < 9 and then (Restored or else Paths.Entry_Is_Absent (Queue))
      then
         Cursor_ID := Working.Cursor;
         if Events then
            Reuse := not Restored and then not Changes.Is_Empty and then Refresh_Subtree;
         else
            Reuse := Cursor_ID = Working.Cursor and then Volume = Working.Volume
              and then (Working.Uploaded_Parents.Is_Empty or else Refresh_Subtree);
         end if;
      end if;
      if Snapshot /= null or else Save_Queue then
         Working.Uploaded_Parents.Clear;
         Working.Cursor := Null_Unbounded_String;
         if not Reuse then
            Working.Listing.Clear;
            Working.Reused := 0;
         end if;
      end if;
      if not Reuse and then (Can_Reuse or else Policy.Watch_Seconds > 30) then
         Cursor_ID := Null_Unbounded_String;
         declare
            Unused : constant Boolean := Events;
            pragma Unreferenced (Unused);
         begin
            null;
         end;
      end if;
      if Policy.Skip_Special then
         if Policy.Propagate_Deletes or else Policy.Detect_Renames then
            Stop ("Cannot skip special files with deletion propagation or rename detection");
         end if;
         Rules_ID := To_Unbounded_String (Crypto.Digest_SHA256_Hex ("skip-special/" & To_String (Rules_ID)));
      end if;
      Reuse_Local := Reuse and then not Policy.Skip_Special and then Working.Rules_ID = Rules_ID;
      Scan ("");
      if Reuse then
         for Row of Working.Listing loop
            Observe (To_String (Row.Name), To_String (Row.Version));
         end loop;
         Working.Reused := Working.Reused + 1;
         Result := Proton_Drive.SDK_Ok;
      else
         Capture := Can_Reuse and then Length (Cursor_ID) > 0 and then Length (Volume) > 0;
         Result := Transfer (Session, Remote, "", Native.Read_Only, Diagnostic,
                             Observe => Observe'Access, Tree => Identity'Access);
      end if;
      if Result = Proton_Drive.SDK_Not_Found then
         if Bound then
            Stop ("Bound Proton sync folder is missing. Check the account and remote path");
         elsif Policy.Propagate_Deletes then
            Stop ("Refusing to propagate deletions from a missing remote root");
         end if;
      else
         Check (Result);
      end if;
      if not Bound then
         --  Never adopt pre-binding state based solely on a session filename.
         for Cursor in Items.Iterate loop
            declare
               Old : constant String := Cache & "/" & Crypto.Digest_SHA256_Hex (Prefix & Entries.Key (Cursor));
            begin
               if not Paths.Entry_Is_Absent (Old) or else not Paths.Entry_Is_Absent (Old & ".folder")
                 or else not Paths.Entry_Is_Absent (Old & ".pair")
               then
                  Stop ("Unbound Proton sync history. Preserve it and use a new state directory");
               end if;
            end;
         end loop;
         if Result = Proton_Drive.SDK_Not_Found then
            Note ("Create remote folder", Remote);
            Full_Refresh := True;
            if not Preview then
               Check (Transfer (Session, Remote, "", Native.Make_Path, Diagnostic, Tree => Identity'Access));
            end if;
            Totals.Folders := Totals.Folders + 1;
         end if;
         if not Preview then
            if Length (Identity.Owner) /= 64 or else Length (Identity.Folder) /= 64 then
               Stop ("Cannot establish Proton sync identity");
            end if;
            Publish (Binding, To_String (Identity.Owner & Identity.Folder));
         end if;
      end if;
      if not Paths.Entry_Is_Absent (Queue) then
         if Paths.Is_Link (Queue) or else FS.Kind (Queue) /= FS.Ordinary_File or else FS.Size (Queue) /= 9
           or else Files.Read_Raw_File (Queue) /= "rescan-v1"
         then
            Stop ("Invalid pending Proton sync request");
         end if;
         Note ((if Restored and then Reuse then "Validated queued listing" else "Rechecking queued tree"), Remote);
      end if;
      Complete := Result = Proton_Drive.SDK_Ok and then (Reuse or else Capture);
      for Cursor in Items.Iterate loop
         Prepare (Entries.Key (Cursor), Items (Cursor));
      end loop;
      Check_Pause;
      if Policy.Detect_Renames and then Rules.Is_Empty then
         Detect_Folders;
      end if;
      for Cursor in Items.Iterate loop
         if Items (Cursor).Here = Directory or else Items (Cursor).There = Directory then
            Process (Entries.Key (Cursor), Entries.Element (Cursor));
         end if;
      end loop;
      if Policy.Detect_Renames then
         Detect_Moves;
      end if;
      if Locked and then Policy.Queue_Offline then
         Plan_Transfers;
      end if;
      for Retry in reverse Boolean loop
         for Cursor in Items.Iterate loop
            if Items (Cursor).Here /= Directory and then Items (Cursor).There /= Directory
              and then Items (Cursor).Pending = Retry
            then
               if Retry then
                  Note ("Retry queued transfer", Entries.Key (Cursor));
               end if;
               Process (Entries.Key (Cursor), Entries.Element (Cursor));
            end if;
         end loop;
      end loop;
      if Totals.Conflicts = 0 then
         for Name of reverse Remove_Folders loop
            Process (Name, Items.Element (Name), Finalize => True);
         end loop;
      end if;
      if Locked and then Policy.Queue_Offline and then Totals.Conflicts = 0
        and then not Paths.Entry_Is_Absent (Journal)
      then
         FS.Delete_File (Journal);
      end if;
      if Locked and then Totals.Conflicts = 0 and then not Paths.Entry_Is_Absent (Queue) then
         if not Paths.Entry_Is_Absent (Saved_List) and then not Paths.Is_Link (Saved_List)
           and then FS.Kind (Saved_List) = FS.Ordinary_File
         then
            FS.Delete_File (Saved_List);
         end if;
         FS.Delete_File (Queue);
      end if;
      Record_Status (if Totals.Conflicts = 0 then "Synced" else "Conflict");
      Locked := False;
      Hostkit.Locks.Release (Guard);
      Diagnostic := (if Totals.Conflicts > 0 then To_Unbounded_String ("Review conflicting files before syncing")
                     else Null_Unbounded_String);
      if Totals.Conflicts = 0 then
         if Can_Reuse and then (Reuse or else Capture) and then not Full_Refresh then
            Working.Local.Move (Next_Local);
            Working.Rules_ID := Rules_ID;
            Working.Tree := To_Unbounded_String (Scope);
            Working.Cursor := Cursor_ID;
            Working.Volume := Volume;
         end if;
         Wait_For_Change;
      end if;
      Release;
      return Totals.Conflicts = 0;
   exception
      when Failed =>
         Record_Status (if Totals.Deferred then "Queued" elsif Is_Paused (Cache) then "Paused" else "Failed");
         Release;
         Hostkit.Locks.Release (Guard);
         return False;
      when others =>
         Record_Status ("Failed");
         Release;
         Hostkit.Locks.Release (Guard);
         Diagnostic := To_Unbounded_String ("Cannot finish Proton tree sync. Check paths, state and permissions");
         return False;
   end Run;
end Backup.Proton_Trees;
