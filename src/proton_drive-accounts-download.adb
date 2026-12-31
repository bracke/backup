with Ada.Calendar;
with Hostkit.Descriptors;
with Hostkit.Metadata;
separate (Proton_Drive.Accounts)
function Download
  (Doc : J.Document; File : J.Node; Node, Address_Key : PGP.Key; Signers : Address_Signers;
   ID, Email, Destination, Revision_ID : String; Item : Account;
   Resume : Boolean; Action : Drive_Action; Diagnostic : out Unbounded_String;
   Completed : in out Transfer_Report;
   Limit : Ada.Directories.File_Size := Ada.Directories.File_Size'Last) return SDK_Status
is
   use GNAT.OS_Lib;
   package Handles renames Hostkit.Descriptors;
   package Meta renames Hostkit.Metadata;
   use type Meta.Entry_Identity;
   use type Meta.Entry_Revision;
   use type Ada.Directories.File_Kind;
   use type Ada.Calendar.Time;
   Active : constant J.Node := Member (Doc, File, "ActiveRevision");
   Current : constant String := Field (Doc, Active, "RevisionID");
   Compare : constant Boolean := Action = Verify_File;
   Use_Pin : constant Boolean := Action in Resume_Pinned | Inspect_Restore;
   Selected : Unbounded_String := To_Unbounded_String (if Revision_ID = "" then Current else Revision_ID);
   function Version return String is (To_String (Selected));
   function Resource return String is (To_String (Item.Volume_Id) & "/files/" & ID & "/revisions/" & Version);
   Content : PGP.Content_Key;
   type Reference is record
      URL, Token, Digest, Enc_Signature : Unbounded_String;
      Cached : Boolean := False;
      Identity : Meta.Entry_Identity;
      Revision : Meta.Entry_Revision;
   end record;
   package References is new Ada.Containers.Vectors (Positive, Reference);
   Blocks : References.Vector;
   Manifest, Signature : Unbounded_String;
   Manifest_Signer : Positive := Signers'First;
   Page : J.Document;
   Reply : Unbounded_String;
   Part : constant String := Destination & ".proton-part";
   Temp : Unbounded_String;
   Reused : Natural := 0;
   Checkpoint : constant String := Destination & ".proton-restore";
   Saved, Expected_Binding : Unbounded_String;
   Retained, Resumed : Boolean := False;
   Cache_Retained : Natural := 0;
   Part_Handle : Handles.Descriptor := Handles.Invalid;
   Part_ID : Meta.Entry_Identity;
   Written : Ada.Directories.File_Size := 0;
   Checkpoint_Error : exception;
   FD : File_Descriptor := Invalid_FD;
   Created : Boolean := False;
   Rejected, Local_Error, Mismatch : exception;
   Different : Boolean := False;
   Original_Size : Ada.Directories.File_Size;
   Modified : Ada.Calendar.Time;

   function Own_Part return Boolean is
     (Created and then Part_ID.Available and then Meta.Entry_Identity_Of (To_String (Temp)) = Part_ID);

   procedure Cleanup is
      OK : Boolean;
   begin
      PGP.Clear (Content);
      if FD /= Invalid_FD then
         Close (FD);
         FD := Invalid_FD;
      end if;
      Handles.Close (Part_Handle);
      if Own_Part then
         Delete_File (To_String (Temp), OK);
         Created := False;
      end if;
   end Cleanup;

   --  A crash can leave plaintext behind. Never reuse, truncate or remove
   --  an earlier attempt's part file, even if its contents look correct.
   procedure Open_Part is
   begin
      for I in Natural range 0 .. (if Resume then 32 else 0) loop
         Temp := To_Unbounded_String (Part);
         if I > 0 then
            Append (Temp, "." & Ada.Strings.Fixed.Trim (I'Image, Ada.Strings.Both));
         end if;
         if Handles.Open_File (To_String (Temp), Handles.Open_Write_Exclusive, Part_Handle) then
            Created := True;
            Part_ID := Handles.Identity_Of (Part_Handle);
            if not Own_Part or else not Backup.Platform.Set_Permissions (To_String (Temp), 8#600#) then
               raise Local_Error;
            end if;
            return;
         end if;
         exit when not Hostkit.Fs.Is_Link (To_String (Temp))
           and then not Ada.Directories.Exists (To_String (Temp));
      end loop;
      raise Local_Error;
   end Open_Part;

   --  Read_Block only calls this after authenticating the ciphertext.
   procedure Compare_Block (Data : PGP.Octets) is
      use Ada.Streams;
      Buffer : PGP.Octets (1 .. 65_536);
      Pos : Stream_Element_Offset := Data'First;
      Count : Integer;
   begin
      while Pos <= Data'Last loop
         Count := Read (FD, Buffer'Address, Integer'Min (Buffer'Length, Integer (Data'Last - Pos + 1)));
         if Count < 0 then
            raise Local_Error;
         elsif Count = 0 or else Buffer (1 .. Stream_Element_Offset (Count)) /=
           Data (Pos .. Pos + Stream_Element_Offset (Count) - 1)
         then
            --  Sync may write a revision only after the remaining blocks authenticate.
            Different := True;
            exit;
         end if;
         Pos := Pos + Stream_Element_Offset (Count);
      end loop;
      CryptoLib.Secure_Wipe.Wipe (Buffer'Address, Buffer'Length);
   exception
      when others =>
         CryptoLib.Secure_Wipe.Wipe (Buffer'Address, Buffer'Length);
         raise;
   end Compare_Block;

   function Store (Data : PGP.Octets) return Boolean is
      use Ada.Streams;
      Pos : Stream_Element_Offset := Data'First;
      Last : Stream_Element_Offset;
   begin
      if Action = Inspect_Restore then
         return True;
      elsif Compare then
         if not Different then
            Compare_Block (Data);
         end if;
      else
         if Data'Length > Limit - Written then
            raise Invalid_Response;
         end if;
         while Pos <= Data'Last loop
            case Handles.Write (Part_Handle, Data (Pos .. Data'Last), Last) is
               when Handles.Transfer_Ok =>
                  if Last < Pos then
                     raise Local_Error;
                  end if;
                  Pos := Last + 1;
               when Handles.Transfer_Interrupted => null;
               when others => raise Local_Error;
            end case;
         end loop;
         Written := Written + Data'Length;
      end if;
      return True;
   end Store;

   function Add_Hash (Entry_Node : J.Node) return Unbounded_String is
      Encoded : constant String := Field (Page, Entry_Node, "Hash");
      Raw : constant String := From_Bytes (Decode_Base64 (Encoded));
   begin
      if Raw'Length /= 32 or else Length (Manifest) >= 32 * Max_Manifest_Entries then
         raise Rejected;
      end if;
      Append (Manifest, Raw);
      return To_Unbounded_String (Raw);
   end Add_Hash;

   --  Pin every manifest page and renewed storage URL to the requested version.
   function Matches_Revision (Source : J.Document; Rev : J.Node) return Boolean is
     (Field (Source, Rev, "ID") = Version
      and then ((Revision_ID = "" and then not Use_Pin) or else
        (Number (Source, Rev, "State") = (if Version = Current then 1 else 2)
         and then Field (Source, Rev, "SignatureEmail") = Email)));

   function Read_Manifest return SDK_Status is
      Next_Index : Positive := 1;
      Result : SDK_Status;
   begin
      loop
         Result := Exchange
           (Revision, Item.Session, "", Reply, Diagnostic, Resource & "?PageSize=100&FromBlockIndex="
            & Ada.Strings.Fixed.Trim (Next_Index'Image, Ada.Strings.Both));
         if Result /= SDK_Ok then
            return Result;
         end if;
         Parse (Reply, Page);
         declare
            Rev : constant J.Node := Member (Page, Page.Root, "Revision");
            List : constant J.Node := Member (Page, Rev, "Blocks");
         begin
            if not Matches_Revision (Page, Rev) or else not J.Is_Present (List)
              or else Page.Kind (List) /= J.Array_Value or else Page.Length (List) > 100
            then
               raise Rejected;
            end if;
            if Next_Index = 1 then
               Signature := To_Unbounded_String (Armor (Page, Rev, "ManifestSignature"));
               declare
                  Images : constant J.Node := Member (Page, Rev, "Thumbnails");
                  Ignored : Unbounded_String;
                  pragma Unreferenced (Ignored);
               begin
                  if not J.Is_Present (Images) or else Page.Kind (Images) /= J.Array_Value then
                     raise Rejected;
                  end if;
                  for I in 1 .. Page.Length (Images) loop
                     Ignored := Add_Hash (Page.Element (Images, I));
                  end loop;
               end;
            end if;
            exit when Page.Length (List) = 0;
            for I in 1 .. Page.Length (List) loop
               declare
                  B : constant J.Node := Page.Element (List, I);
                  URL : constant String := Field (Page, B, "BareURL");
               begin
                  if Number (Page, B, "Index") /= Next_Index or else not Storage_URL (URL) then
                     raise Rejected;
                  end if;
                  Blocks.Append (Reference'(To_Unbounded_String (URL),
                                            To_Unbounded_String (Field (Page, B, "Token")), Add_Hash (B),
                                            To_Unbounded_String (Block_Signature (Page, B, Email)),
                                            others => <>));
                  Next_Index := Next_Index + 1;
               end;
            end loop;
         end;
      end loop;
      --  All block signatures must match the key that verified this revision.
      for I in Signers'Range loop
         if PGP.Verify (Signers (I), To_String (Manifest), To_String (Signature)) then
            Manifest_Signer := I;
            return SDK_Ok;
         end if;
      end loop;
      raise Rejected;
   end Read_Manifest;

   --  Only an explicit pinned restore can select the saved revision.
   --  The signed manifest and its checkpoint binding are still required.
   procedure Load_Checkpoint is
      Text : Unbounded_String;
      State : J.Document;
   begin
      if Hostkit.Fs.Is_Link (Checkpoint) then
         raise Checkpoint_Error;
      elsif not Ada.Directories.Exists (Checkpoint) then
         if Use_Pin then
            Diagnostic := To_Unbounded_String ("No Proton restore checkpoint for this output path");
            raise Checkpoint_Error;
         end if;
         return;
      elsif Ada.Directories.Kind (Checkpoint) /= Ada.Directories.Ordinary_File
        or else Ada.Directories.Size (Checkpoint) not in 1 .. 8192
      then
         raise Checkpoint_Error;
      end if;
      Saved := To_Unbounded_String (Project_Tools.Files.Read_Raw_File (Checkpoint));
      if not Open_Checkpoint (Node, To_String (Saved), Text) then
         raise Checkpoint_Error;
      end if;
      Parse (Text, State);
      declare
         Pinned : constant String := Field (State, State.Root, "RestoreRevision");
      begin
         if not Safe_ID (Pinned) then
            raise Checkpoint_Error;
         elsif Use_Pin then
            Selected := To_Unbounded_String (Pinned);
         elsif Pinned /= Version then
            Diagnostic := To_Unbounded_String
              ("Proton restore revision changed. Retry with --revision " & Pinned & " or choose a new output path");
            raise Checkpoint_Error;
         end if;
         Expected_Binding := To_Unbounded_String (Field (State, State.Root, "Binding"));
      end;
   exception
      when Checkpoint_Error => raise;
      when others => raise Checkpoint_Error;
   end Load_Checkpoint;

   procedure Pin_Manifest is
      Binding : constant String := SHA256_Hex
        ("backup-proton-restore-v1" & ASCII.NUL & To_String (Item.User_Id) & ASCII.NUL & Resource
         & ASCII.NUL & Blocks.Last_Index'Image & ASCII.NUL & SHA256_Hex (To_String (Manifest)));
      Text : constant String := "{""Code"":1000," & JSON_Pair ("RestoreRevision", Version)
        & "," & JSON_Pair ("Binding", Binding) & "}";
      Random : CryptoLib.Random.Random_Source;
      Checked : Unbounded_String;
   begin
      if Length (Saved) > 0 then
         if Expected_Binding /= Binding then
            raise Checkpoint_Error;
         end if;
         return;
      end if;
      CryptoLib.Random.Initialize_Production (Random);
      Saved := To_Unbounded_String (PGP.Writer.Seal (Random, Node, Address_Key, Text));
      if not PGP.Open_Signed (Node, Address_Key, To_String (Saved), Checked) or else Checked /= Text
        or else not Store_Exclusive (Checkpoint, To_String (Saved))
      then
         raise Checkpoint_Error;
      end if;
   end Pin_Manifest;

   function Get_Block is new Read_Storage_Block (Exchange);

   function Cache_Path (B : Reference) return String is
     (Destination & ".proton-block-" & Hex_Text (To_String (B.Digest)));

   Width : constant Positive := Worker_Count ("READS", Parallel);
   type Slot is record
      Index : Natural := 0;
      URL, Token, Data, Error : Unbounded_String;
      Status : SDK_Status := SDK_HTTP_Failed;
   end record;
   Pending : array (1 .. Width) of Slot;

   function Read_Content (Index : Positive; B : Reference) return SDK_Status is
      function Read_One (Renew : Boolean := False) return SDK_Status is
        (Get_Block (Item.Session, Resource, To_String (B.URL), To_String (B.Token), To_String (B.Digest),
                    Index, Matches_Revision'Access, Reply, Diagnostic, Renew));

      procedure Fetch (N : Positive) is
         S : Slot renames Pending (N);
      begin
         S.Status := Exchange (Storage, (others => <>), To_String (S.Token), S.Data, S.Error, To_String (S.URL));
      exception
         when others =>
            S.Error := To_Unbounded_String ("Proton block download failed");
            S.Status := SDK_HTTP_Failed;
      end Fetch;

      function Consume (N : Positive) return SDK_Status is
         S : Slot renames Pending (N);
      begin
         S.Index := 0;
         if S.Status = SDK_Provider_Missing then
            return Read_One (Renew => True);
         end if;
         Reply := S.Data;
         S.Data := Null_Unbounded_String;
         Diagnostic := S.Error;
         return S.Status;
      end Consume;
      Count : Natural := 0;
   begin
      if Width = 1 then
         return Read_One;
      end if;
      for N in Pending'Range loop
         if Pending (N).Index = Index then
            return Consume (N);
         end if;
      end loop;
      for I in Index .. Natural'Min (Blocks.Last_Index, Index + Width - 1) loop
         exit when I > Index and then Resume and then not Hostkit.Fs.Entry_Is_Absent (Cache_Path (Blocks (I)));
         Count := Count + 1;
         Pending (Count) := (Index => I, URL => Blocks (I).URL, Token => Blocks (I).Token, others => <>);
      end loop;
      Run_Workers (Count, Fetch'Access);
      return Consume (1);
   end Read_Content;

   --  Network and cached blocks must pass the same checks before any
   --  plaintext reaches the destination, comparison or inspection callback.
   function Process_Block (B : Reference; Data : String) return Boolean is
      function Verified_Store (Plain : PGP.Octets) return Boolean is
      begin
         if Length (B.Enc_Signature) > 0
           and then not PGP.Verify_Block_Signature
             (Node, Signers (Manifest_Signer), Plain, To_String (B.Enc_Signature))
         then
            raise Rejected;
         end if;
         return Store (Plain);
      end Verified_Store;
   begin
      return PGP.Read_Block (Content, Data, To_String (B.Digest), Verified_Store'Access);
   end Process_Block;

   function Reuse (B : Reference) return Boolean is
      Path : constant String := Cache_Path (B);
      Input : File_Descriptor := Invalid_FD;
      Buffer : String (1 .. 32_768);
      Count : Integer;
      Data : Unbounded_String;
   begin
      if Hostkit.Fs.Is_Link (Path) or else not Ada.Directories.Exists (Path)
        or else Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
      then
         return False;
      end if;
      Input := Open_Read (Path, Binary);
      if Input = Invalid_FD then
         return False;
      end if;
      loop
         Count := Read (Input, Buffer'Address, Buffer'Length);
         exit when Count <= 0 or else Length (Data) + Count > PGP.Max_Wire_Size;
         Append (Data, Buffer (1 .. Count));
      end loop;
      Close (Input);
      Input := Invalid_FD;
      return Count = 0 and then Process_Block (B, To_String (Data));
   exception
      when others =>
         if Input /= Invalid_FD then
            Close (Input);
         end if;
         raise;
   end Reuse;

   function Cache (B : in out Reference; Data : String) return Boolean is
      Path : constant String := Cache_Path (B);
      Output : File_Descriptor := Create_New_File (Path, Binary);
      OK, Closed : Boolean;
      procedure Discard is
      begin
         if B.Identity.Available and then Meta.Entry_Identity_Of (Path) = B.Identity then
            Delete_File (Path, OK);
         end if;
      end Discard;
   begin
      if Output = Invalid_FD then
         return False;
      end if;
      B.Identity := Meta.Entry_Identity_Of (Path);
      OK := Backup.Platform.Set_Permissions (Path, 8#600#)
        and then Write (Output, Data'Address, Data'Length) = Data'Length;
      Close (Output, Closed);
      Output := Invalid_FD;
      if OK and then Closed then
         B.Revision := Meta.Entry_Revision_Of (Path);
         return True;
      end if;
      Discard;
      return False;
   exception
      when others =>
         if Output /= Invalid_FD then
            Close (Output);
            Discard;
         end if;
         raise;
   end Cache;

   --  A later storage request can take minutes. Only remove the same
   --  unchanged file we authenticated or wrote earlier in this restore.
   function Remove_Cache (B : Reference) return Boolean is
      Path : constant String := Cache_Path (B);
   begin
      if not Hostkit.Fs.Is_Link (Path) and then not Ada.Directories.Exists (Path) then
         return True;
      end if;
      return B.Identity.Available and then B.Revision.Available
        and then Meta.Entry_Identity_Of (Path) = B.Identity
        and then Meta.Entry_Revision_Of (Path) = B.Revision
        and then Hostkit.Fs.Delete_File (Path);
   exception
      when others => return False;
   end Remove_Cache;

   Result : SDK_Status;
   Closed : Boolean;
begin
   if not Safe_ID (Version)
     or else (not Use_Pin and then Revision_ID = "" and then Field (Doc, Active, "SignatureEmail") /= Email)
     or else not PGP.Unlock_Content (Node, Field (Doc, File, "ContentKeyPacket"),
                                     Armor (Doc, File, "ContentKeyPacketSignature"), Content)
   then
      raise Rejected;
   end if;
   Diagnostic := Null_Unbounded_String;
   if Resume then
      Load_Checkpoint;
      Resumed := Length (Saved) > 0;
   end if;
   Result := Read_Manifest;
   if Result /= SDK_Ok then
      Cleanup;
      return Result;
   end if;
   if Hostkit.Fs.Is_Link (Destination) then
      raise Local_Error;
   elsif Compare then
      if Ada.Directories.Kind (Destination) /= Ada.Directories.Ordinary_File then
         raise Local_Error;
      end if;
      Original_Size := Ada.Directories.Size (Destination);
      Modified := Ada.Directories.Modification_Time (Destination);
      FD := Open_Read (Destination, Binary);
      if FD = Invalid_FD then
         raise Local_Error;
      end if;
   else
      if Ada.Directories.Exists (Destination) then
         raise Local_Error;
      end if;
      if Resume then
         Pin_Manifest;
      end if;
      if Action = Inspect_Restore then
         for B of Blocks loop
            if Reuse (B) then
               Reused := Reused + 1;
            end if;
         end loop;
         if not Same_Checkpoint (Checkpoint, Saved) then
            raise Checkpoint_Error;
         end if;
         Cleanup;
         Completed := (Outcome => Restore_Inspected, Revision_ID => Selected, Reused_Blocks => Reused,
                       Missing_Blocks => Blocks.Last_Index - Reused, From_Checkpoint => True, others => <>);
         return SDK_Ok;
      end if;
      Open_Part;
   end if;
   for I in 1 .. Blocks.Last_Index loop
      if Resume then
         declare
            Path : constant String := Cache_Path (Blocks (I));
         begin
            Blocks (I).Identity := Meta.Entry_Identity_Of (Path);
            Blocks (I).Revision := Meta.Entry_Revision_Of (Path);
         end;
      end if;
      if Resume and then Reuse (Blocks (I)) then
         Reused := Reused + 1;
         Blocks (I).Cached := True;
      else
         Result := Read_Content (I, Blocks (I));
         if Result /= SDK_Ok then
            Cleanup;
            return Result;
         end if;
         if not Process_Block (Blocks (I), To_String (Reply)) then
            raise Rejected;
         end if;
         if Resume and then Cache (Blocks (I), To_String (Reply)) then
            Blocks (I).Cached := True;
         end if;
      end if;
      if not Compare then
         Advance (Written, I, Blocks.Last_Index);
      end if;
   end loop;
   if Compare then
      declare
         Extra : Character;
         Count : constant Integer := Read (FD, Extra'Address, 1);
      begin
         if Count < 0 or else Hostkit.Fs.Is_Link (Destination)
           or else Ada.Directories.Size (Destination) /= Original_Size
           or else Ada.Directories.Modification_Time (Destination) /= Modified
         then
            raise Local_Error;
         elsif Different or else Count /= 0 then
            raise Mismatch;
         end if;
      end;
   end if;
   if Compare then
      Close (FD, Closed);
      FD := Invalid_FD;
   else
      Closed := Handles.Close (Part_Handle);
   end if;
   if Resume and then not Same_Checkpoint (Checkpoint, Saved) then
      raise Checkpoint_Error;
   end if;
   if not Closed or else (not Compare and then
     (not Own_Part or else Ada.Directories.Size (To_String (Temp)) /= Written
      or else not Hostkit.Fs.Move_Exclusive (To_String (Temp), Destination)))
   then
      raise Local_Error;
   end if;
   Created := False;
   Cleanup;
   for B of Blocks loop
      if B.Cached and then not Remove_Cache (B) then
         Cache_Retained := Cache_Retained + 1;
      end if;
   end loop;
   if Resume then
      Retained := not Remove_Checkpoint (Checkpoint, Saved);
   end if;
   Completed := (Outcome => (if Compare then Content_Matched else Downloaded),
                 Revision_ID => Selected, From_Checkpoint => Resumed,
                 Reused_Blocks => Reused, Downloaded_Blocks => Blocks.Last_Index - Reused,
                 Preserved_Part => not Compare and then Temp /= Part,
                 Checkpoint_Retained => Retained, Retained_Cache_Files => Cache_Retained, others => <>);
   return SDK_Ok;
exception
   when Checkpoint_Error =>
      Cleanup;
      if Length (Diagnostic) = 0 then
         Diagnostic := To_Unbounded_String
           ("Cannot verify or save the Proton restore checkpoint. Use a new output path");
      end if;
      return SDK_Invalid_Config;
   when Mismatch =>
      Cleanup;
      Diagnostic := To_Unbounded_String (Status_Text (SDK_Content_Mismatch));
      return SDK_Content_Mismatch;
   when Rejected | Invalid_Response | Constraint_Error =>
      Cleanup;
      Diagnostic := To_Unbounded_String ("Unable to verify Proton file key, revision manifest or block");
      return SDK_Crypto_Unavailable;
   when Local_Error | Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
      Cleanup;
      Diagnostic := To_Unbounded_String
        (if Compare then "Cannot verify the local file. Check that it is readable and unchanged"
         else "Cannot create native download. Choose a new writable file path");
      return SDK_Invalid_Config;
   when others =>
      Cleanup;
      raise;
end Download;
