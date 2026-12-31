with Ada.Unchecked_Deallocation;
with Ada.Characters.Handling;
with Ada.Calendar;
with CryptoLib.Hashes;
with Http_Client.Auth;
separate (Proton_Drive.Accounts)
function Create_Node
  (Item : Account; Parent : PGP.Key; Signer : in out PGP.Key; Parent_ID, Email, Name, Lookup, Local : String;
   Node : in out PGP.Key; Target : Revision_Target;
   Folder, Resume : Boolean; Diagnostic : out Unbounded_String;
   Completed : in out Transfer_Report; Created_ID : access Unbounded_String := null;
   Mode : Drive_Action := Upload) return SDK_Status
is
   use GNAT.OS_Lib;
   use type Ada.Directories.File_Kind;
   use type Ada.Calendar.Time;
   package W renames PGP.Writer;
   package Hash renames CryptoLib.Hashes;
   Volume : constant String := To_String (Item.Volume_Id);
   Random : CryptoLib.Random.Random_Source;
   Reopened : PGP.Key;
   Updating : constant Boolean := Length (Target.ID) > 0;
   Content, Verified : PGP.Content_Key;
   Keys : W.Node_Data;
   Packet, Signature, Reply, Link, Version, Manifest, Sizes, Code : Unbounded_String;
   Doc : J.Document;
   FD : File_Descriptor := Invalid_FD;
   Started, Committing : Boolean := False;
   Status : SDK_Status := SDK_Ok;
   Failed, Bad_Data, Local_Error : exception;
   Block_Size : Natural := 0;
   type Buffer_Access is access String;
   procedure Free is new Ada.Unchecked_Deallocation (String, Buffer_Access);
   Chunk : Buffer_Access;
   Count, Reused : Natural := 0;
   Size : Ada.Directories.File_Size := 0;
   Modified : Ada.Calendar.Time;
   Digest : Hash.SHA1_Context;
   Total : Ada.Directories.File_Size := 0;
   Checkpoint : constant String := Local & ".proton-upload";
   Source_Hash : Hash.SHA256_Context;
   Binding, Saved_Data : Unbounded_String;
   Recovering, Active, Saved : Boolean := False;
   Resume_Error : exception;

   function Image (N : Natural) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Both));
   function B64 (Value : String) return String renames Http_Client.Auth.Base64_Encode;
   function Pair (Field_Name : String; Value : Unbounded_String) return String is
     (JSON_Pair (Field_Name, To_String (Value)));

   procedure Clear is
   begin
      if Chunk /= null then
         CryptoLib.Secure_Wipe.Wipe (Chunk.all'Address, Chunk'Length);
         Free (Chunk);
      end if;
      if FD /= Invalid_FD then
         Close (FD);
         FD := Invalid_FD;
      end if;
      PGP.Clear (Node);
      PGP.Clear (Reopened);
      PGP.Clear (Content);
      PGP.Clear (Verified);
   end Clear;

   procedure Call (Op : Endpoint; Resource : String; Payload : String := ""; Token : String := "") is
      Session : Session_Info;
   begin
      if Op in Send_Block | Storage then
         if not Storage_URL (Resource) then
            raise Bad_Data;
         end if;
         Session.Access_Token := To_Unbounded_String (Token);
      else
         Session := Item.Session;
      end if;
      Status := Exchange (Op, Session, Payload, Reply, Diagnostic, Resource);
      if Status /= SDK_Ok then
         raise Failed;
      end if;
      if Op not in Send_Block | Storage then
         Parse (Reply, Doc);
      end if;
   end Call;

   --  Bind the checkpoint to this source, account and encrypted namespace.
   --  A timestamp and size alone do not catch a same-size replacement.
   function Identity (Context : in out Hash.SHA256_Context) return String is
     (SHA256_Hex ((if Updating then "backup-proton-revision-v1" & ASCII.NUL & To_String (Target.ID)
                   else "backup-proton-upload-v1") & ASCII.NUL & To_String (Item.User_Id)
                  & ASCII.NUL & Volume & ASCII.NUL & Parent_ID & ASCII.NUL & Lookup
                  & ASCII.NUL & From_Bytes (PGP.Octets (Hash.Finalize (Context)))));

   procedure Hash_Remaining (Amount : Ada.Directories.File_Size) is
      Buffer : String (1 .. 65_536);
      Left : Ada.Directories.File_Size := Amount;
      N : Natural;
   begin
      while Left > 0 loop
         N := Natural (Ada.Directories.File_Size'Min (Left, Buffer'Length));
         if Read (FD, Buffer'Address, N) /= N then
            raise Local_Error;
         end if;
         Hash.Update (Source_Hash, To_Bytes (Buffer (1 .. N)));
         Left := Left - Ada.Directories.File_Size (N);
      end loop;
      CryptoLib.Secure_Wipe.Wipe (Buffer'Address, Buffer'Length);
   exception
      when others =>
         CryptoLib.Secure_Wipe.Wipe (Buffer'Address, Buffer'Length);
         raise;
   end Hash_Remaining;

   procedure Prepare is
   begin
      if Hostkit.Fs.Is_Link (Checkpoint) then
         raise Resume_Error;
      end if;
      Hash.Initialize_SHA256 (Source_Hash);
      Hash_Remaining (Size);
      Binding := To_Unbounded_String (Identity (Source_Hash));
      Hash.Initialize_SHA256 (Source_Hash);
      Lseek (FD, 0, Seek_Set);
   end Prepare;

   procedure Save_Draft is
      Text : constant String := "{""Code"":1000," & Pair ("Binding", Binding) & ","
        & Pair ("Link", Link) & "," & Pair ("Revision", Version) & ","
        & (if Updating then Pair ("Base", Target.Base) & "," & Pair ("Packet", Packet)
           else Pair ("Key", Keys.Private_Key) & "," & Pair ("Token", Keys.Token) & ","
           & Pair ("TokenSignature", Keys.Token_Signature) & "," & Pair ("Packet", Packet) & ","
           & Pair ("Signature", Signature)) & "}";
      Sealed : constant String := W.Seal (Random, Parent, Signer, Text);
      Checked : Unbounded_String;
   begin
      if not PGP.Open_Signed (Parent, Signer, Sealed, Checked) or else Checked /= Text
        or else not Store_Exclusive (Checkpoint, Sealed)
      then
         raise Resume_Error;
      end if;
      Saved_Data := To_Unbounded_String (Sealed);
      Saved := True;
   end Save_Draft;

   procedure Load_Draft is
      Text, Password : Unbounded_String;
   begin
      if Ada.Directories.Kind (Checkpoint) /= Ada.Directories.Ordinary_File
        or else Ada.Directories.Size (Checkpoint) not in 1 .. 8192
      then
         raise Resume_Error;
      end if;
      Saved_Data := To_Unbounded_String (Project_Tools.Files.Read_Raw_File (Checkpoint));
      if not Open_Draft (Parent, Signer, To_String (Saved_Data), Text) then
         raise Resume_Error;
      end if;
      Parse (Text, Doc);
      Link := To_Unbounded_String (Field (Doc, Doc.Root, "Link"));
      Version := To_Unbounded_String (Field (Doc, Doc.Root, "Revision"));
      if Field (Doc, Doc.Root, "Binding") /= Binding or else not Safe_ID (To_String (Link))
        or else not Safe_ID (To_String (Version))
      then
         raise Resume_Error;
      end if;
      if Updating then
         --  A lost commit reply can leave our own revision active.
         if Link /= Target.ID or else Packet /= Field (Doc, Doc.Root, "Packet")
           or else (Length (Target.Required_Base) > 0 and then Target.Required_Base /= Field (Doc, Doc.Root, "Base"))
           or else (Target.Base /= Version and then Target.Base /= Field (Doc, Doc.Root, "Base"))
         then
            raise Resume_Error;
         end if;
         Saved := True;
         return;
      end if;
      Packet := To_Unbounded_String (Field (Doc, Doc.Root, "Packet"));
      Signature := To_Unbounded_String (Armor (Doc, Doc.Root, "Signature"));
      if not PGP.Open_Token (Parent, Armor (Doc, Doc.Root, "Token"), Password)
        or else not PGP.Verify (Signer, To_String (Password), Armor (Doc, Doc.Root, "TokenSignature"))
        or else not PGP.Unlock (Armor (Doc, Doc.Root, "Key"), To_String (Password), Node)
        or else not PGP.Unlock_Content (Node, To_String (Packet), To_String (Signature), Content)
      then
         raise Resume_Error;
      end if;
      Saved := True;
   end Load_Draft;

   procedure Start is
      Password, Checked : Unbounded_String;
      Encrypted_Name : Unbounded_String;
      Common : Unbounded_String;
   begin
      if Updating then
         Link := Target.ID;
         Call (Revision_Draft, Volume & "/files/" & To_String (Link) & "/revisions",
               "{" & Pair ("CurrentRevisionID", Target.Base) & ",""ClientUID"":null,""IntendedUploadSize"":null}");
         Started := True;
         Version := To_Unbounded_String (Field (Doc, Member (Doc, Doc.Root, "Revision"), "ID"));
         if not Safe_ID (To_String (Version)) or else Version = Target.Base then
            raise Bad_Data;
         end if;
         return;
      end if;
      W.Generate (Random, Parent, Signer, Node, Keys);
      Encrypted_Name := To_Unbounded_String (W.Seal (Random, Parent, Signer, Name));
      if not PGP.Open_Token (Parent, To_String (Keys.Token), Password)
        or else not PGP.Verify (Signer, To_String (Password), To_String (Keys.Token_Signature))
        or else not PGP.Unlock (To_String (Keys.Private_Key), To_String (Password), Reopened)
        or else not PGP.Open_Signed (Parent, Signer, To_String (Encrypted_Name), Checked) or else Checked /= Name
      then
         raise Bad_Data;
      end if;
      Common := To_Unbounded_String
        ("{" & JSON_Pair ("ParentLinkID", Parent_ID) & "," & Pair ("Name", Encrypted_Name) & ","
         & JSON_Pair ("Hash", Lookup) & "," & Pair ("NodeKey", Keys.Private_Key) & ","
         & Pair ("NodePassphrase", Keys.Token) & "," & Pair ("NodePassphraseSignature", Keys.Token_Signature) & ",");
      if Folder then
         declare
            Secret : constant String := W.Passphrase (Random);
            Sealed : constant String := W.Seal (Random, Node, Node, Secret);
         begin
            if not PGP.Open_Signed (Reopened, Reopened, Sealed, Checked) or else Checked /= Secret then
               raise Bad_Data;
            end if;
            Call (Folder_Create, Volume & "/folders", To_String (Common)
                  & JSON_Pair ("SignatureEmail", Email) & "," & JSON_Pair ("NodeHashKey", Sealed) & "}");
            Link := To_Unbounded_String (Field (Doc, Member (Doc, Doc.Root, "Folder"), "ID"));
         end;
      else
         W.New_Content (Random, Node, Content, Packet, Signature);
         Call (Draft, Volume & "/files", To_String (Common)
               & JSON_Pair ("SignatureAddress", Email) & "," & Pair ("ContentKeyPacket", Packet) & ","
               & Pair ("ContentKeyPacketSignature", Signature)
               & "," & JSON_Pair ("MIMEType",
                 (if Name'Length >= 4 and then Ada.Characters.Handling.To_Lower (Name (Name'Last - 3 .. Name'Last))
                    = ".zip" then "application/zip" else "application/octet-stream"))
               & ",""ClientUID"":null,""IntendedUploadSize"":null}");
         Started := True;
         declare
            File : constant J.Node := Member (Doc, Doc.Root, "File");
         begin
            Link := To_Unbounded_String (Field (Doc, File, "ID"));
            Version := To_Unbounded_String (Field (Doc, File, "RevisionID"));
         end;
         if not Safe_ID (To_String (Version)) then
            raise Bad_Data;
         end if;
      end if;
      if not Safe_ID (To_String (Link)) then
         raise Bad_Data;
      end if;
   end Start;

   function Same (Data : PGP.Octets; Plain : String) return Boolean is
      use Ada.Streams;
   begin
      return Data'Length = Plain'Length and then
        (for all I in Plain'Range =>
           Data (Data'First + Stream_Element_Offset (I - Plain'First)) = Character'Pos (Plain (I)));
   end Same;

   procedure Account_Block (Plain, Sum : String) is
      Pos : Positive := Plain'First;
   begin
      Count := Count + 1;
      Total := Total + Ada.Directories.File_Size (Plain'Length);
      Append (Manifest, Sum);
      while Pos <= Plain'Last loop
         declare
            Last : constant Positive := Positive'Min (Plain'Last, Pos + 65_535);
            Bytes : constant PGP.Octets := To_Bytes (Plain (Pos .. Last));
         begin
            Hash.Update (Digest, Bytes);
            if Resume then
               Hash.Update (Source_Hash, Bytes);
            end if;
            Pos := Last + 1;
         end;
      end loop;
      if Count > 1 then
         Append (Sizes, ',');
      end if;
      Append (Sizes, Image (Plain'Length));
   end Account_Block;

   function Next_Size return Natural is
     (Natural (Ada.Directories.File_Size'Min (Size - Total, Ada.Directories.File_Size (Block_Size))));

   --  Use the server's block list, including any successful upload whose
   --  acknowledgement was lost. Never sign a prefix based on server hashes alone.
   procedure Check_Prefix (Data, Sum, Encrypted : String) is
      N : constant Natural := Next_Size;
      function Matches (Plain : PGP.Octets) return Boolean is
        (Same (Plain, Chunk (1 .. N)) and then
           (Encrypted = "" or else PGP.Verify_Block_Signature (Node, Signer, Plain, Encrypted)));
   begin
      if N = 0 or else Read (FD, Chunk.all'Address, N) /= N
        or else not PGP.Read_Block (Content, Data, Sum, Matches'Access)
      then
         raise Resume_Error;
      end if;
      Account_Block (Chunk (1 .. N), Sum);
      CryptoLib.Secure_Wipe.Wipe (Chunk.all'Address, Chunk'Length);
   end Check_Prefix;

   Width : constant Positive := Worker_Count ("WRITES", Parallel);
   type Slot is record
      URL, Token, Data, Error : Unbounded_String;
      Result : SDK_Status := SDK_HTTP_Failed;
   end record;
   Pending : array (1 .. Width) of Slot;
   Queued : Natural := 0;

   procedure Flush is
      procedure Post (N : Positive) is
         S : Slot renames Pending (N);
         Scoped : Session_Info;
         Ignored : Unbounded_String;
      begin
         Scoped.Access_Token := S.Token;
         S.Result := Send_Storage (Send_Block, Scoped, To_String (S.Data), Ignored, S.Error, To_String (S.URL));
      exception
         when others =>
            S.Error := To_Unbounded_String ("Proton block upload failed");
            S.Result := SDK_HTTP_Failed;
      end Post;
   begin
      if Queued = 0 then
         return;
      elsif not Can_Send then
         raise Local_Error;
      end if;
      Run_Workers (Queued, Post'Access);
      for N in 1 .. Queued loop
         if Pending (N).Result /= SDK_Ok then
            Diagnostic := Pending (N).Error;
            Status := Pending (N).Result;
            raise Failed;
         end if;
         Pending (N) := (others => <>);
      end loop;
      Queued := 0;
   end Flush;

   procedure Dispatch (URL, Token, Data : String) is
   begin
      if not Storage_URL (URL) or else Token = "" then
         raise Bad_Data;
      elsif Width = 1 then
         Call (Send_Block, URL, Data, Token);
      else
         Queued := Queued + 1;
         Pending (Queued) := (To_Unbounded_String (URL), To_Unbounded_String (Token),
                              To_Unbounded_String (Data), others => <>);
         if Queued = Width then
            Flush;
         end if;
      end if;
   end Dispatch;

   procedure Send (Plain : String) is
      Wire, Enc_Sig : Unbounded_String;
      Proof : PGP.Octets := To_Bytes (To_String (Code));
      function Matches (Data : PGP.Octets) return Boolean is
        (Same (Data, Plain) and then PGP.Verify_Block_Signature (Node, Signer, Data, To_String (Enc_Sig)));
      procedure Post (Data : String) is
         Sum : constant String := From_Bytes (PGP.Octets (SHA256_Of (Data)));
      begin
         if not PGP.Read_Block (Verified, Data, Sum, Matches'Access) then
            raise Bad_Data;
         end if;
         for I in 1 .. Natural'Min (Proof'Length, Data'Length) loop
            declare
               use Ada.Streams;
               J : constant Stream_Element_Offset := Stream_Element_Offset (I);
            begin
               Proof (J) := Proof (J) xor Character'Pos (Data (I));
            end;
         end loop;
         Call (Reserve_Block, "", "{" & Pair ("AddressID", Item.Session.Address_Id)
               & "," & JSON_Pair ("VolumeID", Volume) & "," & Pair ("LinkID", Link)
               & "," & Pair ("RevisionID", Version) & ",""ThumbnailList"":[],""BlockList"":[{""Index"":"
               & Image (Count + 1) & "," & Pair ("EncSignature", Enc_Sig)
               & ",""Verifier"":{" & JSON_Pair ("Token", B64 (From_Bytes (Proof))) & "}}]}");
         declare
            List : constant J.Node := Member (Doc, Doc.Root, "UploadLinks");
         begin
            if not J.Is_Present (List) or else Doc.Kind (List) /= J.Array_Value or else Doc.Length (List) /= 1 then
               raise Bad_Data;
            end if;
            declare
               B : constant J.Node := Doc.Element (List, 1);
            begin
               if Number (Doc, B, "Index") /= Count + 1 then
                  raise Bad_Data;
               end if;
               Dispatch (Field (Doc, B, "BareURL"), Field (Doc, B, "Token"), Data);
            end;
         end;
         Account_Block (Plain, Sum);
      end Post;
   begin
      W.Encrypt_Block (Random, Node, Signer, Content, Plain, Wire, Enc_Sig);
      Post (To_String (Wire));
   end Send;

   procedure Verify_Draft is
   begin
      Call (Verification, Volume & "/links/" & To_String (Link) & "/revisions/" & To_String (Version)
            & "/verification");
      if Field (Doc, Doc.Root, "ContentKeyPacket") /= Packet
        or else not PGP.Unlock_Content (Node, To_String (Packet), To_String (Signature), Verified)
      then
         raise Bad_Data;
      end if;
      Code := To_Unbounded_String (From_Bytes (Decode_Base64 (Field (Doc, Doc.Root, "VerificationCode"))));
      if Length (Code) not in 1 .. 1024 then
         raise Bad_Data;
      end if;
   end Verify_Draft;

   --  Drafts can contain gaps when concurrent requests finish out of order.
   --  A present block is reusable only after authenticating its actual bytes.
   package Flags is new Ada.Containers.Vectors (Positive, Boolean);
   Accepted : Flags.Vector;
   Verified_Hashes : Unbounded_String;
   Gaps : Natural := 0;

   procedure Skip_Missing is
      N : constant Natural := Next_Size;
   begin
      if N = 0 or else Read (FD, Chunk.all'Address, N) /= N then
         raise Resume_Error;
      end if;
      Account_Block (Chunk (1 .. N), [1 .. 32 => ASCII.NUL]);
      Accepted.Append (False);
      Gaps := Gaps + 1;
   end Skip_Missing;

   procedure Transfer is
      Last : Natural;
   begin
      if Active and then Total /= Size then
         raise Resume_Error;
      end if;
      if Mode = Inspect_Upload then
         --  Finish validating the local digest without reserving or sending blocks.
         Hash_Remaining (Size - Total);
      else
         while Total < Size loop
            Last := Next_Size;
            if Read (FD, Chunk.all'Address, Last) /= Last then
               raise Local_Error;
            end if;
            if Count < Accepted.Last_Index and then Accepted (Count + 1) then
               Account_Block (Chunk (1 .. Last), Slice (Verified_Hashes, Count * 32 + 1, Count * 32 + 32));
            else
               Send (Chunk (1 .. Last));
            end if;
            Advance (Total, Count, Natural ((Size + Ada.Directories.File_Size (Block_Size) - 1)
                                            / Ada.Directories.File_Size (Block_Size)));
         end loop;
         Flush;
      end if;
      if Read (FD, Chunk.all'Address, 1) /= 0 or else Ada.Directories.Size (Local) /= Size
        or else Ada.Directories.Modification_Time (Local) /= Modified
        or else (Resume and then Identity (Source_Hash) /= Binding)
      then
         raise Local_Error;
      end if;
      CryptoLib.Secure_Wipe.Wipe (Chunk.all'Address, Chunk'Length);
   end Transfer;

   function Revision_Path return String is
     (Volume & "/files/" & To_String (Link) & "/revisions/" & To_String (Version));

   procedure Finish is
      SHA1 : constant String := Hex_Text (From_Bytes (PGP.Octets (Hash.Finalize (Digest))));
      Attr : constant String := "{""Common"":{""Size"":" & Ada.Strings.Fixed.Trim (Size'Image, Ada.Strings.Both)
        & ",""BlockSizes"":[" & To_String (Sizes) & "],""Digests"":{""SHA1"":""" & SHA1 & """}}}";
      Signed : constant String := W.Sign (Signer, To_String (Manifest));
   begin
      if not PGP.Verify (Signer, To_String (Manifest), Signed) then
         raise Bad_Data;
      end if;
      Committing := True;
      Call (Commit, Revision_Path, "{" & JSON_Pair ("ManifestSignature", Signed)
            & "," & JSON_Pair ("SignatureAddress", Email)
            & "," & JSON_Pair ("XAttr", W.Seal (Random, Node, Signer, Attr))
            & ",""ChecksumVerified"":false,""Photo"":null}");
   end Finish;

   function Get_Block is new Read_Storage_Block (Exchange);

   function Matches_Revision (Source : J.Document; Rev : J.Node) return Boolean is
     (Field (Source, Rev, "ID") = Version and then Number (Source, Rev, "State") = Boolean'Pos (Active));

   procedure Read_Back (Recover : Boolean := False) is
      Index : Positive := 1;
      Signed : Unbounded_String;
   begin
      loop
         Call (Revision, Revision_Path & "?PageSize=100&FromBlockIndex=" & Image (Index));
         declare
            Rev : constant J.Node := Member (Doc, Doc.Root, "Revision");
            List : constant J.Node := Member (Doc, Rev, "Blocks");
         begin
            if Field (Doc, Rev, "ID") /= Version or else not J.Is_Present (List)
              or else Doc.Kind (List) /= J.Array_Value or else Doc.Length (List) > 100
            then
               raise Bad_Data;
            end if;
            declare
               State : constant Natural := Number (Doc, Rev, "State");
            begin
               if State > 1 or else (not Recover and then State /= 1)
                 or else (Index > 1 and then Active /= (State = 1))
               then
                  raise Bad_Data;
               end if;
               Active := State = 1;
            end;
            if Index = 1 and then (not Recover or else Active) then
               Signed := To_Unbounded_String (Armor (Doc, Rev, "ManifestSignature"));
            end if;
            exit when Doc.Length (List) = 0;
            if not Recover and then Doc.Length (List) > Count - Index + 1 then
               raise Bad_Data;
            end if;
            for I in 1 .. Doc.Length (List) loop
               declare
                  B : constant J.Node := Doc.Element (List, I);
                  Expected : constant String := From_Bytes (Decode_Base64 (Field (Doc, B, "Hash")));
                  Encrypted : constant String := Block_Signature (Doc, B, Email);
                  function Signed_Block (Plain : PGP.Octets) return Boolean is
                    (PGP.Verify_Block_Signature (Node, Signer, Plain, Encrypted));
               begin
                  if Recover and then not Active then
                     declare
                        Actual : constant Natural := Number (Doc, B, "Index");
                     begin
                        if Actual > Max_Manifest_Entries or else Actual > Index + 7 then
                           raise Bad_Data;
                        end if;
                        while Index < Actual loop
                           Skip_Missing;
                           Index := Index + 1;
                        end loop;
                     end;
                  end if;
                  if Number (Doc, B, "Index") /= Index or else Expected'Length /= 32
                    or else (not Recover and then Slice (Manifest, 32 * Index - 31, 32 * Index) /= Expected)
                    or else (Recover and then Total >= Size)
                  then
                     raise Bad_Data;
                  end if;
                  Status := Get_Block
                    (Item.Session, Revision_Path, Field (Doc, B, "BareURL"), Field (Doc, B, "Token"),
                     Expected, Index, Matches_Revision'Access, Reply, Diagnostic);
                  if Status /= SDK_Ok then
                     raise Failed;
                  elsif Length (Reply) > Block_Size + (PGP.Max_Wire_Size - PGP.Max_Block_Size) then
                     raise Bad_Data;
                  elsif Recover then
                     Check_Prefix (To_String (Reply), Expected, Encrypted);
                     Accepted.Append (True);
                  elsif Encrypted /= "" then
                     if not PGP.Read_Block (Content, To_String (Reply), Expected, Signed_Block'Access) then
                        raise Bad_Data;
                     end if;
                  elsif From_Bytes (PGP.Octets (SHA256_Of (To_String (Reply)))) /= Expected then
                     raise Bad_Data;
                  end if;
                  Index := Index + 1;
               end;
            end loop;
         end;
      end loop;
      if Index /= Count + 1 or else ((not Recover or else Active)
        and then not PGP.Verify (Signer, To_String (Manifest), To_String (Signed)))
      then
         raise Bad_Data;
      end if;
   end Read_Back;
begin
   if not Valid_Name (Name) then
      Diagnostic := To_Unbounded_String ("Invalid native Proton Drive name");
      return SDK_Invalid_Config;
   end if;
   if not Folder then
      Recovering := Resume and then Ada.Directories.Exists (Checkpoint);
      --  On recovery Load_Draft checks the original base against the signed
      --  checkpoint, since a lost commit reply may leave our own revision active.
      if not Recovering and then Length (Target.Required_Base) > 0 and then Target.Base /= Target.Required_Base then
         Diagnostic := To_Unbounded_String ("Proton revision changed. Check the active revision again");
         return SDK_Invalid_Config;
      end if;
      if Hostkit.Fs.Is_Link (Local) or else Ada.Directories.Kind (Local) /= Ada.Directories.Ordinary_File then
         raise Local_Error;
      end if;
      Size := Ada.Directories.Size (Local);
      Modified := Ada.Directories.Modification_Time (Local);
      Block_Size := Upload_Block_Size (Size);
      if Size = 0 and then Mode in Sync_File | Sync_With_Parents | Confirm_Upload then
         --  A zero-byte file has a signed empty manifest and no block reservations.
         Block_Size := 1;
      elsif Block_Size = 0 then
         Diagnostic := To_Unbounded_String ("Native upload requires a nonempty file of at most 2 TiB");
         return SDK_Invalid_Config;
      end if;
      Chunk := new String (1 .. Block_Size);
      FD := Open_Read (Local, Binary);
      if FD = Invalid_FD then
         raise Local_Error;
      end if;
   end if;
   CryptoLib.Random.Initialize_Production (Random);
   if Resume then
      Prepare;
   end if;
   if Updating then
      Packet := Target.Packet;
      Signature := Target.Signature;
      if not PGP.Unlock_Content (Node, To_String (Packet), To_String (Signature), Content) then
         raise Bad_Data;
      end if;
   end if;
   if Recovering then
      Load_Draft;
   elsif Mode in Inspect_Upload | Recover_Upload | Confirm_Upload then
      raise Resume_Error;
   else
      Start;
      if Resume then
         Save_Draft;
      end if;
   end if;
   if not Folder then
      Hash.Initialize_SHA1 (Digest);
      if Recovering then
         Read_Back (Recover => True);
         if Mode = Confirm_Upload and then not Active then
            raise Resume_Error;
         end if;
         Reused := Count - Gaps;
         if Gaps > 0 and then Mode /= Inspect_Upload then
            --  Rebuild the manifest in file order after validating the entire
            --  sparse draft. No server-supplied digest can fill a hole.
            Verified_Hashes := Manifest;
            Manifest := Null_Unbounded_String;
            Sizes := Null_Unbounded_String;
            Count := 0;
            Total := 0;
            Hash.Initialize_SHA1 (Digest);
            Hash.Initialize_SHA256 (Source_Hash);
            Lseek (FD, 0, Seek_Set);
         end if;
         if Updating and then Active /= (Target.Base = Version) then
            raise Resume_Error;
         end if;
      end if;
      if Saved and then not Same_Checkpoint (Checkpoint, Saved_Data) then
         raise Resume_Error;
      end if;
      if not Active and then Mode /= Inspect_Upload and then Size > 0 then
         Verify_Draft;
      end if;
      Transfer;
      if Saved and then not Same_Checkpoint (Checkpoint, Saved_Data) then
         raise Resume_Error;
      end if;
      if Mode = Inspect_Upload then
         Completed := (Outcome => (if Active then Commit_Inspected else Draft_Inspected),
                       Revision_ID => Version, From_Checkpoint => True, Reused_Blocks => Reused,
                       Missing_Blocks => Gaps + Natural ((Size - Total + Ada.Directories.File_Size (Block_Size) - 1)
                                                  / Ada.Directories.File_Size (Block_Size)), others => <>);
         Clear;
         return SDK_Ok;
      end if;
      if not Active then
         Finish;
         Read_Back;
      end if;
      --  An active checkpoint was verified without a second commit.
      Completed := (Outcome => (if not Committing then Commit_Confirmed
                                elsif Updating then Revision_Added else File_Created),
                    Revision_ID => Version, From_Checkpoint => Recovering,
                    Reused_Blocks => Reused, Uploaded_Blocks => Count - Reused,
                    Checkpoint_Retained => Saved and then not Remove_Checkpoint (Checkpoint, Saved_Data),
                    others => <>);
   end if;
   if Created_ID /= null then
      Created_ID.all := Link;
   end if;
   Clear;
   return SDK_Ok;
exception
   when others =>
      Clear;
      if Mode = Inspect_Upload then
         Diagnostic := To_Unbounded_String ("Cannot verify the Proton upload checkpoint, archive or remote blocks");
      elsif Saved then
         Diagnostic := To_Unbounded_String
           ("Upload not confirmed. Checkpoint retained. Retry with --remote-resume and the same source and path");
      elsif Resume and then not Started and then Status = SDK_Ok then
         Diagnostic := To_Unbounded_String
           ("Cannot resume upload. Check the source, destination, checkpoint and other running uploads");
      elsif Committing then
         Diagnostic := To_Unbounded_String ("Could not confirm upload. Check My Files before retrying");
      elsif Started then
         Diagnostic := To_Unbounded_String ("Upload stopped before commit. An incomplete draft may remain");
      elsif Status = SDK_Ok or else Length (Diagnostic) = 0 then
         Diagnostic := To_Unbounded_String ("Cannot create Proton node. Check source, size, keys and destination");
      end if;
      return (if Status = SDK_Ok then SDK_Operations_Unavailable else Status);
end Create_Node;
