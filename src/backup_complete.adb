with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

procedure Backup_Complete is
   package CLI renames Ada.Command_Line;
   use Ada.Strings.Unbounded;
   use Ada.Text_IO;
   type Value_Kind is (Flag, File_Name, Choice, Variable_Name);
   Fish : constant Boolean := CLI.Argument_Count = 1 and then CLI.Argument (1) = "--fish";
   Zsh : constant Boolean := CLI.Argument_Count = 1 and then CLI.Argument (1) = "--zsh";
   PowerShell : constant Boolean := CLI.Argument_Count = 3 and then CLI.Argument (1) = "--powershell";

   function Arg (N : Positive) return String is
   begin
      if CLI.Argument_Count /= 3 then
         return "";
      end if;
      declare
         Text : constant String := CLI.Argument (N);
      begin
         --  A leading @ keeps empty arguments intact on older PowerShell.
         if PowerShell and then Text'Length > 0 and then Text (1) = '@' then
            return "" & Text (2 .. Text'Last);
         end if;
         return Text;
      end;
   end Arg;

   --  Text with indexes that start at 1.
   function From_One (Text : String) return String is
      Result : constant String (1 .. Text'Length) := Text;
   begin
      return Result;
   end From_One;

   --  Bash splits words at '=', so after --name= it passes neither the option
   --  nor the '=' with the word. Its command line up to the cursor has both.
   function Split_Option return String is
      package Env renames Ada.Environment_Variables;
      Line  : constant String := Env.Value ("COMP_LINE", "");
      Point : constant String := Env.Value ("COMP_POINT", "");
      Last  : Natural := Line'Last;
      First : Positive;
   begin
      if PowerShell or else CLI.Argument_Count /= 3 or else Line = "" then
         return "";
      end if;
      if Point /= "" and then Point'Length < 9 and then (for all C of Point => C in '0' .. '9') then
         Last := Natural'Min (Last, Natural'Value (Point));
      end if;
      First := Last + 1;
      while First > 1 and then Line (First - 1) /= ' ' loop
         First := First - 1;
      end loop;
      return (if Last - First >= 2 and then Line (First .. First + 1) = "--"
                and then Arg (2) /= Line (First .. Last)
              then Line (First .. Last) else "");
   end Split_Option;

   Whole : constant String := From_One (Split_Option);
   Equals : constant Natural := Ada.Strings.Fixed.Index (Whole, "=");
   Word : constant String :=
     From_One (if Equals > 0 then Whole (Equals + 1 .. Whole'Last) else Arg (2));
   Split : constant Natural := Ada.Strings.Fixed.Index (Word, "=");
   Inline : constant Boolean := Split > 2 and then Word (1 .. 2) = "--";
   Key : constant String :=
     (if Equals > 0 then Whole (Whole'First .. Equals - 1)
      elsif Inline then Word (Word'First .. Split - 1) else Arg (3));
   Lead : constant String := (if Inline then Word (1 .. Split) else "");
   Prefix : constant String := Word (Lead'Length + 1 .. Word'Last);
   Has_Value : Boolean := False;
   Candidates : Unbounded_String;

   function Matches (Name : String) return Boolean is
     (Name'Length >= Prefix'Length and then Name (Name'First .. Name'First + Prefix'Length - 1) = Prefix);

   procedure Variable (Name, Value : String) is
      pragma Unreferenced (Value);
   begin
      if Matches (Name) and then (for all C of Name => C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_') then
         Put_Line (Lead & Name);
      end if;
   end Variable;

   procedure Option (Name : String; Kind : Value_Kind := Flag; Label, Values : String := "") is
      First : Positive := Values'First;
      Escaped : Unbounded_String;
   begin
      if Fish then
         Put_Line (Name (Name'First + 2 .. Name'Last) & "|" & Kind'Image & "|" & Label & "|" & Values);
      elsif Zsh then
         case Kind is
            when Flag => Put_Line (Name);
            when File_Name => Put_Line (Name & ":file:_files");
            when Variable_Name => Put_Line (Name & "[" & Label & "]:environment variable:_parameters -g ""*export*""");
            when Choice =>
               for C of Values loop
                  if C = ':' then
                     Append (Escaped, '\');
                  end if;
                  Append (Escaped, C);
               end loop;
               Put_Line (Name & "[" & Label & "]:value:(" & To_String (Escaped) & ")");
         end case;
      elsif Key = Name and then Kind /= Flag
        and then not (Key = "--verify" and then Prefix'Length >= 2 and then Matches ("--native"))
      then
         Has_Value := True;
         if Kind = Variable_Name then
            Ada.Environment_Variables.Iterate (Variable'Access);
         elsif Kind = Choice then
            for I in Values'First .. Values'Last + 1 loop
               if I > Values'Last or else Values (I) = ' ' then
                  if Matches (Values (First .. I - 1)) then
                     Put_Line (Lead & Values (First .. I - 1));
                  end if;
                  First := I + 1;
               end if;
            end loop;
         end if;
      elsif not Inline and then Matches (Name)
        and then (PowerShell or else (Word'Length >= 2 and then Word (1 .. 2) = "--"))
      then
         Append (Candidates, Name & ASCII.LF);
         if PowerShell and then Name = "--compression" then
            Append (Candidates, Name & "=" & ASCII.LF);
         end if;
      end if;
   end Option;
begin
   if not Fish and then not Zsh and then CLI.Argument_Count /= 3 then
      CLI.Set_Exit_Status (CLI.Failure);
      return;
   end if;
   Option ("--help");
   Option ("--help-advanced");
   Option ("--version");
   Option ("--manifest");
   Option ("--deterministic");
   Option ("--dry-run");
   Option ("--list", File_Name);
   Option ("--list-json");
   Option ("--verify", File_Name);
   Option ("--extract", File_Name);
   Option ("--output-dir", File_Name);
   Option ("--only");
   Option ("--exclude");
   Option ("--skip-existing");
   Option ("--overwrite");
   Option ("--rename-existing");
   Option ("--compression", Choice, "Compression mode", "auto store deflate bzip2 lzma zstd");
   Option ("--symlinks", Choice, "Symlink handling", "skip store-link follow");
   Option ("--ignore", File_Name);
   Option ("--prefix");
   Option ("--max-file-size");
   Option ("--max-total-size");
   Option ("--encrypt");
   Option ("--password-file", File_Name);
   Option ("--password-env", Variable_Name, "Password environment variable", "");
   Option ("--password-prompt");
   Option ("--cipher", Choice, "Encryption cipher", "aes256-gcm");
   Option ("--catalog", File_Name);
   Option ("--index", File_Name);
   Option ("--query");
   Option ("--list-archives");
   Option ("--list-contents");
   Option ("--verify-catalog");
   Option ("--remote");
   Option ("--remote-config", File_Name);
   Option ("--upload");
   Option ("--sync");
   Option ("--restore-remote");
   Option ("--remote-require-encrypted");
   Option ("--remote-resume");
   Option ("--create-job", File_Name);
   Option ("--run-job", File_Name);
   Option ("--job", File_Name);
   Option ("--job-schedule", Choice, "Job schedule", "preview install status remove");
   Option ("--retention-policy", Choice, "Retention policy", "count: daily: weekly: monthly: tiered:");
   Option ("--incremental-from", File_Name);
   Option ("--incremental-from-manifest", File_Name);
   Option ("--incremental-delta");
   Option ("--dedup");
   Option ("--json-errors");
   Option ("--pcloud-oauth-url");
   Option ("--pcloud-oauth-token");
   Option ("--proton-drive-login");
   Option ("--native");
   Option ("--check-native", File_Name);
   Option ("--quota-native", File_Name);
   Option ("--unlock-native", File_Name);
   Option ("--logout-native", File_Name);
   Option ("--list-native", File_Name);
   Option ("--revisions-native", File_Name);
   Option ("--mkdir-native", File_Name);
   Option ("--move-native", File_Name);
   Option ("--move-folder-native", File_Name);
   Option ("--lookup-key-native", File_Name);
   Option ("--check-key-native");
   Option ("--create-share-native", File_Name);
   Option ("--invite-native", File_Name);
   Option ("--invite-external-native", File_Name);
   Option ("--public-link-native", File_Name);
   Option ("--accept-native", File_Name);
   Option ("--decline-native", File_Name);
   Option ("--inbox-native", File_Name);
   Option ("--share-access-native", File_Name);
   Option ("--restore-parts-native", File_Name);
   Option ("--restore-shared-file-native", File_Name);
   Option ("--shares-native", File_Name);
   Option ("--list-share-native", File_Name);
   Option ("--sync-share-native", File_Name);
   Option ("--upload-share-native", File_Name);
   Option ("--restore-share-native", File_Name);
   Option ("--list-trash-names-native", File_Name);
   Option ("--list-trash-native", File_Name);
   Option ("--delete-trash-native", File_Name);
   Option ("--untrash-native", File_Name);
   Option ("--trash-native", File_Name);
   Option ("--sync-service", Choice, "Proton sync service",
           "preview preview-macos preview-windows setup start stop restart status enable disable");
   Option ("--sync-pause", File_Name);
   Option ("--sync-resume", File_Name);
   Option ("--sync-status", File_Name);
   Option ("--sync-dashboard", File_Name);
   Option ("--sync-tree");
   Option ("--sync-ignore", File_Name);
   Option ("--advanced");
   Option ("--two-way");
   Option ("--detect-renames");
   Option ("--propagate-deletes");
   Option ("--skip-special");
   Option ("--prefer-local");
   Option ("--prefer-remote");
   Option ("--keep-both");
   Option ("--ask-conflicts");
   Option ("--queue-offline");
   Option ("--notify");
   Option ("--watch");
   Option ("--revision");
   Option ("--new-revision");
   Option ("--if-revision");
   Option ("--if-missing");
   Option ("--resume-pinned");
   Option ("--parents");
   Option ("--recursive");
   Option ("--fingerprint");
   Option ("--signer");
   Option ("--recipient");
   Option ("--contributor");
   Option ("--update");
   Option ("--password");
   Option ("--clear-password");
   Option ("--permanent");
   Option ("--pcloud-clean-temp");
   Option ("--pcloud-check");
   if Zsh then
      Put_Line ("*:file:_files");
   elsif not Has_Value then
      declare
         First : Positive := 1;
         List : constant String := To_String (Candidates);
      begin
         for I in List'Range loop
            if List (I) = ASCII.LF then
               Put_Line (List (First .. I - 1));
               First := I + 1;
            end if;
         end loop;
      end;
   end if;
end Backup_Complete;
