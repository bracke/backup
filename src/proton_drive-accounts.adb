with Ada.Characters.Handling;
with Proton_Drive.Multipart;
with Proton_Drive.Transparency;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Strings.Fixed;
with Ada.Real_Time;
with Ada.Unchecked_Deallocation;
with Ada.Environment_Variables;
with Backup.Keyring;
with Hostkit.Descriptors;
with Backup.Platform;
with CryptoLib.Argon2;
with CryptoLib.ChaCha20_Poly1305;
with CryptoLib.Errors;
with CryptoLib.Secure_Wipe;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Hostkit.Locks;
with Http_Client.Auth;
with Http_Client.Clients;
with Http_Client.Errors;
with Http_Client.Retry;
with Http_Client.Requests;
with Http_Client.Request_Bodies;
with Http_Client.Responses;
with Http_Client.Response_Streams;
with Http_Client.Types;
with Http_Client.URI;
with Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Project_Tools.Files;
with Proton_Drive.SRP;
with Proton_Drive.OpenPGP;

package body Proton_Drive.Accounts is
   use Ada.Strings.Unbounded;
   use type Ada.Directories.File_Size;
   use type CryptoLib.Errors.Status;
   use type Http_Client.Errors.Result_Status;
   use type Jsonlib.Documents.Value_Kind;
   package J renames Jsonlib.Documents;
   Invalid_Response : exception;

   function Variable (Kind : Credential_Kind) return String is
     (case Kind is
         when Session_Key => "BACKUP_PROTON_SESSION_KEY_FILE",
         when Mailbox => "BACKUP_PROTON_MAILBOX_PASSWORD_FILE");

   Keyring : constant String := "BACKUP_PROTON_KEYRING_ACCOUNT";

   function Configured (Kind : Credential_Kind) return Boolean is
     (Ada.Environment_Variables.Exists (Variable (Kind)) or else Ada.Environment_Variables.Exists (Keyring));

   function Keyring_Secret (Kind : Credential_Kind) return String is
      User : constant String := Ada.Environment_Variables.Value (Keyring);
      Service : constant String := (if Kind = Session_Key then "backup-proton-session" else "backup-proton-mailbox");
   begin
      if User'Length not in 1 .. 255 or else User (User'First) = '-'
        or else (for some C of User => C < ' ' or else C = ASCII.DEL)
        or else Ada.Environment_Variables.Exists (Variable (Session_Key))
        or else Ada.Environment_Variables.Exists (Variable (Mailbox))
      then
         raise Credential_Error;
      end if;
      return Backup.Keyring.Lookup (Service, User);
   end Keyring_Secret;

   function Credential (Kind : Credential_Kind) return String is
      package Handles renames Hostkit.Descriptors;
      package Meta renames Hostkit.Metadata;
      use type Meta.Entry_Identity;
      use type Meta.Entry_Revision;
      use type Ada.Directories.File_Kind;
      use type Ada.Streams.Stream_Element_Offset;
      Path : constant String := Ada.Environment_Variables.Value (Variable (Kind), "");
      Input : Handles.Descriptor := Handles.Invalid;
      Buffer : Ada.Streams.Stream_Element_Array (1 .. 1_026);
      Last : Ada.Streams.Stream_Element_Offset := 0;
      Next : Ada.Streams.Stream_Element_Offset;
      Revision : Meta.Entry_Revision;
      procedure Clear is
      begin
         Handles.Close (Input);
         CryptoLib.Secure_Wipe.Wipe (Buffer'Address, Buffer'Length);
      end Clear;
   begin
      if Ada.Environment_Variables.Exists (Keyring) then
         return Keyring_Secret (Kind);
      end if;
      if Path = "" or else Hostkit.Fs.Is_Link (Path)
        or else Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
        or else not Meta.Private_To_Current_User (Path)
        or else not Handles.Open_File (Path, Handles.Open_Read, Input)
        or else not Handles.Identity_Of (Input).Available
        or else Handles.Identity_Of (Input) /= Meta.Entry_Identity_Of (Path)
      then
         raise Credential_Error;
      end if;
      Revision := Meta.Entry_Revision_Of (Path);
      while Last < Buffer'Last loop
         case Handles.Read (Input, Buffer (Last + 1 .. Buffer'Last), Next) is
            when Handles.Transfer_End_Of_File => exit;
            when Handles.Transfer_Ok =>
               if Next <= Last then
                  raise Credential_Error;
               end if;
               Last := Next;
            when Handles.Transfer_Interrupted => null;
            when others => raise Credential_Error;
         end case;
      end loop;
      if not Revision.Available or else Meta.Entry_Revision_Of (Path) /= Revision
        or else Handles.Identity_Of (Input) /= Meta.Entry_Identity_Of (Path)
        or else not Meta.Private_To_Current_User (Path)
      then
         raise Credential_Error;
      end if;
      if Last > 0 and then Character'Val (Buffer (Last)) = ASCII.LF then
         Last := Last - 1;
         if Last > 0 and then Character'Val (Buffer (Last)) = ASCII.CR then
            Last := Last - 1;
         end if;
      end if;
      if Last not in 1 .. 1_023
        or else (for some B of Buffer (1 .. Last) => Character'Val (B) in ASCII.NUL | ASCII.LF | ASCII.CR)
      then
         raise Credential_Error;
      end if;
      return Result : constant String := From_Bytes (Buffer (1 .. Last)) do
         Clear;
      end return;
   exception
      when others =>
         Clear;
         raise Credential_Error;
   end Credential;

   function Upload_Block_Size (Size : Ada.Directories.File_Size) return Natural is
      Legacy_Size : constant := 256 * 1024;
   begin
      --  Resume checkpoints bind the archive digest. Keep the original
      --  block layout for all sizes supported before large-file uploads.
      if Size in 1 .. Legacy_Size * 16_384 then
         return Legacy_Size;
      elsif Size in 1 .. Proton_Drive.OpenPGP.Max_Block_Size * Max_Manifest_Entries then
         return Proton_Drive.OpenPGP.Max_Block_Size;
      end if;
      return 0;
   end Upload_Block_Size;

   function Worker_Count (Name : String; Enabled : Boolean) return Positive is
      Value : constant String := Ada.Environment_Variables.Value ("BACKUP_PROTON_PARALLEL_" & Name, "1");
   begin
      return (if Enabled and then Value'Length = 1 and then Value (Value'First) in '1' .. '8'
              then Positive'Value (Value) else 1);
   end Worker_Count;

   --  Each child has its own slot. Leaving this scope joins all workers,
   --  including on failure. Only the caller touches account credentials.
   procedure Run_Workers (Count : Positive; Work : not null access procedure (Index : Positive)) is
      procedure Start (Index : Positive) is
      begin
         if Index = Count then
            Work (Index);
         else
            declare
               task Worker with Storage_Size => 12 * 1024 * 1024;
               task body Worker is
               begin
                  Work (Index);
               end Worker;
            begin
               Start (Index + 1);
            end;
         end if;
      end Start;
   begin
      Start (1);
   end Run_Workers;

   package RT renames Ada.Real_Time;
   protected Bandwidth is
      procedure Reserve (Bytes, Limit : Positive; Ready : out RT.Time);
   private
      Next : RT.Time := RT.Time_First;
   end Bandwidth;
   protected body Bandwidth is
      procedure Reserve (Bytes, Limit : Positive; Ready : out RT.Time) is
         use type RT.Time;
         Now : constant RT.Time := RT.Clock;
      begin
         if Next < Now then
            Next := Now;
         end if;
         Next := Next + RT.To_Time_Span (Duration (Long_Float (Bytes) / Long_Float (Limit)));
         Ready := Next;
      end Reserve;
   end Bandwidth;

   function Rate_Limit return Natural is
      Value : constant String := Ada.Environment_Variables.Value ("BACKUP_PROTON_KIB_PER_SECOND", "0");
   begin
      if Value'Length not in 1 .. 7 or else (for some C of Value => C not in '0' .. '9')
        or else Natural'Value (Value) > Natural'Last / 1024
      then
         raise Constraint_Error;
      end if;
      return Natural'Value (Value) * 1024;
   end Rate_Limit;

   procedure Pace (Bytes, Limit : Natural) is
      Ready : RT.Time;
   begin
      if Limit > 0 and then Bytes > 0 then
         Bandwidth.Reserve (Bytes, Limit, Ready);
         delay until Ready;
      end if;
   end Pace;

   type Block_Producer is limited new Http_Client.Request_Bodies.Body_Producer with record
      Data : Unbounded_String;
      Position, Limit : Natural := 0;
   end record;

   overriding function Read_Some
     (Item : in out Block_Producer; Buffer : out String; Count : out Natural) return Http_Client.Errors.Result_Status;
   overriding function Reset (Item : in out Block_Producer) return Http_Client.Errors.Result_Status;

   overriding function Read_Some
     (Item : in out Block_Producer; Buffer : out String; Count : out Natural) return Http_Client.Errors.Result_Status
   is
   begin
      Count := Natural'Min (Buffer'Length, Length (Item.Data) - Item.Position);
      if Item.Limit > 0 then
         Count := Natural'Min (Count, Natural'Max (1024, Item.Limit / 10));
         Pace (Count, Item.Limit);
      end if;
      if Count > 0 then
         Buffer (Buffer'First .. Buffer'First + Count - 1) :=
           Slice (Item.Data, Item.Position + 1, Item.Position + Count);
         Item.Position := Item.Position + Count;
      end if;
      return Http_Client.Errors.Ok;
   end Read_Some;

   overriding function Reset (Item : in out Block_Producer) return Http_Client.Errors.Result_Status is
   begin
      Item.Position := 0;
      return Http_Client.Errors.Ok;
   end Reset;

   function Storage_URL (URL : String) return Boolean is
      Target : Http_Client.URI.URI_Reference;
   begin
      if Http_Client.URI.Parse (URL, Target) /= Http_Client.Errors.Ok then
         return False;
      end if;
      declare
         Host : constant String := Http_Client.URI.Host (Target);
         Suffix : constant String := "-storage.proton.me";
      begin
         return Ada.Strings.Fixed.Index (URL, "https://" & Host & "/") = URL'First
           and then (for all C of Host => C in 'a' .. 'z' | '0' .. '9' | '-' | '.')
           and then (Host = "storage.proton.me"
                     or else (Host'Length > Suffix'Length
                              and then Host (Host'Last - Suffix'Length + 1 .. Host'Last) = Suffix));
      end;
   end Storage_URL;

   subtype Transient_Status is Natural with Static_Predicate => Transient_Status in 429 | 502 | 503 | 504;

   function Execute_With_Retry
     (Operation : Endpoint;
      Attempt : not null access function
        (Code : out Natural; Fields : out Http_Client.Headers.Header_List) return SDK_Status;
      Wait : not null access procedure (Seconds : Duration)) return SDK_Status
   is
      use Http_Client;
      Options : constant Retry.Retry_Options :=
        (Respect_Retry_After => True, Maximum_Retry_After => 0, others => <>);
      Code, Pause : Natural;
      Fields : Headers.Header_List;
      Result : SDK_Status;
   begin
      for Number in 1 .. 3 loop
         Result := Attempt (Code, Fields);
         --  Links is a read-only metadata lookup sent as a POST.
         exit when Number = 3 or else Operation not in My_Files | User_Keys | Key_Salts | Address_Keys
           | Children | Links | Revision | Storage | Verification | Trash_Page | Latest_Event | Volume_Events | Shares
           | Share_Details | Access_List | Public_Links | Inbox_Page | Invitation_Details | Epoch_Proof | Public_Keys
           or else Result not in SDK_HTTP_Failed | SDK_Rate_Limited
           or else Code not in Transient_Status;
         Pause := 0;
         if Headers.Contains (Fields, "Retry-After") then
            --  Never shorten a server's requested delay. Leave long waits
            --  and unsupported or conflicting headers to the caller.
            exit when Headers.Count (Fields, "Retry-After") /= 1
              or else not Retry.Retry_After_Delay (Headers.Get (Fields, "Retry-After"), Options, Pause)
              or else Pause > 10_000;
         end if;
         Wait (Duration (Natural'Max (Number, Pause / 1_000)));
      end loop;
      return Result;
   end Execute_With_Retry;

   function Send_Once
     (Operation : Endpoint;
      Session : Session_Info;
      Payload : String;
      Response : out Unbounded_String;
      Diagnostic : out Unbounded_String;
      Resource : String; Code : out Natural; Fields : out Http_Client.Headers.Header_List) return SDK_Status
   is
      use Http_Client;
      Path : constant String :=
        (case Operation is
            when Link_Modulus => "/core/v4/auth/modulus",
            when Challenge => "/core/v4/auth/info",
            when Request_Code => "/core/v4/users/code",
            when Authenticate | Sign_Out => "/core/v4/auth",
            when Two_Factor => "/core/v4/auth/2fa",
            when Rotate => "/auth/refresh",
            when User_Keys => "/core/v4/users",
            when Epoch_Proof => "/kt/v1/epochs/" & Resource,
            when Public_Keys => "/core/v4/keys/all?Email=" & Resource & "&InternalOnly=1",
            when Key_Salts => "/core/v4/keys/salts",
            when Address_Keys => "/core/v4/addresses",
            when Children | Links | Revision | Draft | Folder_Create | Verification | Commit | Trash_Link |
                 Revision_Draft | Rename_Link | Restore_Link | Delete_Link | Volume_Events =>
               "/drive/v2/volumes/" & Resource,
            when Storage | Send_Block => Resource,
            when Move_Link | Trash_Page | Latest_Event | Create_Share => "/drive/volumes/" & Resource,
            when Reserve_Block => "/drive/blocks",
            when Shares => "/drive/shares",
            when Access_List .. Access_Resend | Create_Invitation | External_Invitation =>
               "/drive/v2/shares/" & Resource,
            when Inbox_Page | Reject_Invitation | Invitation_Details | Join_Share =>
                "/drive/v2/shares/invitations" & Resource,
            when Public_Links | Remove_Public_Link | Share_Details | Create_Link | Update_Link =>
               "/drive/shares/" & Resource,
            when My_Files => "/drive/v2/shares/my-files");
      Method : constant Types.Method_Name :=
        (case Operation is
            when Sign_Out | Access_Remove | Remove_Public_Link => Types.DELETE,
            when Update_Link | Access_Edit | Commit | Rename_Link | Move_Link | Restore_Link => Types.PUT,
            when My_Files .. Children | Revision | Storage | Verification | Trash_Page | Latest_Event |
                 Volume_Events | Shares | Share_Details | Access_List | Public_Links | Inbox_Page |
                 Invitation_Details | Epoch_Proof | Public_Keys | Link_Modulus => Types.GET,
            when others => Types.POST);
      Target : URI.URI_Reference;
      H : Headers.Header_List := Headers.Empty;
      Req : Requests.Request;
      Reply : Responses.Response;
      Options : Clients.Execution_Options := Clients.Default_Execution_Options;
      Multipart : aliased Block_Producer;

      procedure Header (Key, Value : String) is
      begin
         if Headers.Set (H, Key, Value) /= Errors.Ok then
            raise Invalid_Response;
         end if;
      end Header;

      function Read_Storage return SDK_Status is
         package Streams renames Response_Streams;
         Stream : Streams.Streaming_Response;
         Buffer : String (1 .. 32_768);
         Last : Natural;
         Result : SDK_Status := SDK_HTTP_Failed;
         Status : Errors.Result_Status;
         function Stream_Failure return SDK_Status is
           (if Status in Errors.Connection_Failed | Errors.DNS_Failed | Errors.Not_Connected | Errors.Timeout
              | Errors.Proxy_Connection_Failed then SDK_Offline else SDK_HTTP_Failed);
         Ignored : Errors.Result_Status;
         pragma Unreferenced (Ignored);
      begin
         Status := Clients.Execute_Stream (Req, Stream, Options);
         if Status /= Errors.Ok then
            Ignored := Streams.Close (Stream);
            return Stream_Failure;
         end if;
         Code := Natural (Streams.Status_Code (Stream));
         if Code = 200 then
            while not Streams.End_Of_Body (Stream) loop
               Status := Streams.Read_Some (Stream, Buffer, Last);
               if Status /= Errors.Ok
                 or else Length (Response) + Last > Proton_Drive.OpenPGP.Max_Wire_Size
                 or else (Last = 0 and then not Streams.End_Of_Body (Stream))
               then
                  Ignored := Streams.Close (Stream);
                  return Stream_Failure;
               end if;
               Pace (Last, Multipart.Limit);
               Append (Response, Buffer (1 .. Last));
            end loop;
            Result := SDK_Ok;
            Diagnostic := Null_Unbounded_String;
         elsif Code in 401 | 403 then
            Diagnostic := To_Unbounded_String ("Proton storage token rejected");
            Result := SDK_Provider_Missing;
         elsif Code in Transient_Status then
            Fields := Streams.Headers (Stream);
            if Code = 429 then
               Diagnostic := To_Unbounded_String ("Proton storage rate limit reached. Retry later");
               Result := SDK_Rate_Limited;
            else
               Diagnostic := To_Unbounded_String ("Proton storage returned HTTP" & Code'Image);
            end if;
         end if;
         Ignored := Streams.Close (Stream);
         return Result;
      exception
         when others =>
            Ignored := Streams.Close (Stream);
            raise;
      end Read_Storage;
   begin
      Code := 0;
      Fields := Headers.Empty;
      Response := Null_Unbounded_String;
      Diagnostic := To_Unbounded_String ("Proton HTTPS request failed");
      Options.Max_Response_Size :=
        (if Operation = Storage then Proton_Drive.OpenPGP.Max_Wire_Size
         elsif Operation in Revision | Links then 8_388_608 else 1_048_576);
      Options.Max_Body_Size := Options.Max_Response_Size;
      if Operation in Storage | Send_Block then
         Multipart.Limit := Rate_Limit;
      end if;
      if Operation = Storage then
         Header ("pm-storage-token", Payload);
      elsif Operation = Send_Block then
         declare
            Boundary : constant String := "backup-" & SHA256_Hex (Payload) (1 .. 40);
            CRLF : constant String := ASCII.CR & ASCII.LF;
         begin
            Header ("pm-storage-token", To_String (Session.Access_Token));
            Header ("Content-Type", "multipart/form-data; boundary=" & Boundary);
            Multipart.Data := To_Unbounded_String
              ("--" & Boundary & CRLF & "Content-Disposition: form-data; name=""Block""; filename=""blob"""
               & CRLF & "Content-Type: application/octet-stream" & CRLF & CRLF);
            Append (Multipart.Data, Payload);
            Append (Multipart.Data, CRLF & "--" & Boundary & "--" & CRLF);
         end;
      else
         Header ("x-pm-appversion", "external-drive-backup@0.1.0-alpha");
         Header ("Accept", "application/vnd.protonmail.v1+json");
         Header ("Content-Type", "application/json");
      end if;
      if Operation in Challenge | Authenticate | Two_Factor and then Length (Session.Verification_Token) > 0 then
         Header ("x-pm-human-verification-token-type", To_String (Session.Verification_Method));
         Header ("x-pm-human-verification-token", To_String (Session.Verification_Token));
      end if;
      if Operation not in Challenge | Authenticate | Request_Code | Storage | Send_Block then
         Header ("x-pm-uid", To_String (Session.UID));
         if Operation /= Rotate then
            Header ("Authorization", "Bearer " & To_String (Session.Access_Token));
         end if;
      end if;
      --  Execute performs one request with peer verification and no redirect.
      if URI.Parse ((if Operation in Storage | Send_Block then Path else "https://drive-api.proton.me" & Path),
                    Target) /= Errors.Ok
        or else Requests.Create (Method, Target, Req, H,
           (if Operation in Storage | Send_Block then "" else Payload)) /= Errors.Ok
        --  Execute consumes the producer synchronously within this scope.
        or else (Operation = Send_Block and then Requests.Set_Body
          (Req, Request_Bodies.From_Fixed_Length_Stream
             (Multipart'Unchecked_Access, Length (Multipart.Data), Replayable => False)) /= Errors.Ok)
      then
         return SDK_HTTP_Failed;
      elsif Operation = Storage then
         return Read_Storage;
      end if;
      case Clients.Execute (Clients.Create, Req, Reply, Options) is
         when Errors.Ok => null;
         when Errors.Connection_Failed | Errors.DNS_Failed | Errors.Not_Connected | Errors.Timeout |
              Errors.Proxy_Connection_Failed =>
            Diagnostic := To_Unbounded_String ("Unable to reach Proton Drive");
            return SDK_Offline;
         when others => return SDK_HTTP_Failed;
      end case;
      Code := Natural (Responses.Status_Code (Reply));
      if Code in Transient_Status then
         Fields := Responses.Headers (Reply);
      end if;
      if Code = 409 and then Operation = Revision_Draft then
         Diagnostic := To_Unbounded_String ("Proton file changed or has a draft. Check My Files before retrying");
         return SDK_HTTP_Failed;
      elsif Code = 401 then
         Diagnostic := To_Unbounded_String ("Proton session expired or authentication rejected");
         return SDK_Provider_Missing;
      elsif Code = 429 then
         Diagnostic := To_Unbounded_String ("Proton rate limit reached. Retry later");
         return SDK_Rate_Limited;
      elsif Code not in 200 .. 299 then
         if Operation in Challenge | Authenticate | Two_Factor and then Code in 400 | 403 | 422 then
            Response := To_Unbounded_String (Responses.Response_Body (Reply));
         end if;
         Diagnostic := To_Unbounded_String ("Proton rejected " & Operation'Image & " with HTTP" & Code'Image);
         return SDK_HTTP_Failed;
      end if;
      Response := To_Unbounded_String (Responses.Response_Body (Reply));
      Diagnostic := Null_Unbounded_String;
      return SDK_Ok;
   exception
      when others =>
         Code := 0;
         Diagnostic := To_Unbounded_String ("Proton request failed without a usable response");
         return SDK_HTTP_Failed;
   end Send_Once;

   function Send
     (Operation : Endpoint; Session : Session_Info; Payload : String;
      Response, Diagnostic : out Unbounded_String; Resource : String := "") return SDK_Status
   is
      function Attempt (Code : out Natural; Fields : out Http_Client.Headers.Header_List) return SDK_Status is
        (Send_Once (Operation, Session, Payload, Response, Diagnostic, Resource, Code, Fields));

      procedure Wait (Seconds : Duration) is
      begin
         delay Seconds;
      end Wait;
   begin
      return Execute_With_Retry (Operation, Attempt'Access, Wait'Access);
   end Send;

   function Member (Doc : J.Document; Object : J.Node; Name : String) return J.Node is
   begin
      if not J.Is_Present (Object) or else Doc.Kind (Object) /= J.Object_Value then
         raise Invalid_Response;
      end if;
      return Doc.Member (Object, Name);
   end Member;

   function Field (Doc : J.Document; Object : J.Node; Name : String) return String is
      N : constant J.Node := Member (Doc, Object, Name);
   begin
      if not J.Is_Present (N) or else Doc.Kind (N) /= J.String_Value then
         raise Invalid_Response;
      end if;
      declare
         Value : constant String := Doc.As_String (N);
      begin
         if Value'Length not in 1 .. 8192
           or else (Name /= "Modulus" and then (for some C of Value => C <= ' ' or else C = ASCII.DEL))
         then
            raise Invalid_Response;
         end if;
         return Value;
      end;
   end Field;

   function Number (Doc : J.Document; Object : J.Node; Name : String) return Natural is
      N : constant J.Node := Member (Doc, Object, Name);
   begin
      if not J.Is_Present (N) or else Doc.Kind (N) /= J.Integer_Value then
         raise Invalid_Response;
      end if;
      return Natural (Doc.As_Integer (N));
   end Number;

   function Flag (Doc : J.Document; Name : String) return Boolean is
      Value : constant J.Node := Member (Doc, Doc.Root, Name);
   begin
      if J.Is_Present (Value) then
         if Doc.Kind (Value) = J.Boolean_Value then
            return Doc.As_Boolean (Value);
         elsif Doc.Kind (Value) = J.Integer_Value and then Number (Doc, Doc.Root, Name) in 0 .. 1 then
            return Number (Doc, Doc.Root, Name) = 1;
         end if;
      end if;
      raise Invalid_Response;
   end Flag;

   procedure Parse (Data : Unbounded_String; Doc : in out J.Document; Expected : Natural := 1000) is
      Error : Jsonlib.Errors.Error_Info;
   begin
      Jsonlib.Parsers.Parse (To_String (Data), Doc, Error);
      if Jsonlib.Errors.Failed (Error) or else Number (Doc, Doc.Root, "Code") /= Expected then
         raise Invalid_Response;
      end if;
   end Parse;

   procedure Tokens (Doc : J.Document; Session : in out Session_Info; Optional : Boolean := False) is
      Value : Session_Info := Session;
   begin
      if not Optional or else Doc.Has_Member (Doc.Root, "AccessToken") then
         Value.Access_Token := To_Unbounded_String (Field (Doc, Doc.Root, "AccessToken"));
      end if;
      if not Optional or else Doc.Has_Member (Doc.Root, "RefreshToken") then
         Value.Refresh_Token := To_Unbounded_String (Field (Doc, Doc.Root, "RefreshToken"));
      end if;
      if Doc.Has_Member (Doc.Root, "UID") and then Field (Doc, Doc.Root, "UID") /= Value.UID then
         raise Invalid_Response;
      end if;
      Session := Value;
   end Tokens;
   package PGP renames Proton_Drive.OpenPGP;
   Unsupported : exception;
   function Armor (Doc : J.Document; Object : J.Node; Name : String) return String is
      Value : constant J.Node := Member (Doc, Object, Name);
   begin
      if not J.Is_Present (Value) or else Doc.Kind (Value) /= J.String_Value then
         raise Unsupported;
      end if;
      return Doc.As_String (Value);
   end Armor;
   --  Older manifests omit per-block signatures. Never treat a supplied but
   --  invalid signature as absent or use server metadata to select a new key.
   function Block_Signature (Doc : J.Document; Block : J.Node; Email : String) return String is
      N : constant J.Node := Member (Doc, Block, "EncSignature");
   begin
      if Doc.Has_Member (Block, "SignatureEmail") and then Field (Doc, Block, "SignatureEmail") /= Email then
         raise Invalid_Response;
      end if;
      if not Doc.Has_Member (Block, "EncSignature") then
         return "";
      elsif not J.Is_Present (N) or else Doc.Kind (N) /= J.String_Value then
         raise Invalid_Response;
      end if;
      return Result : constant String := Doc.As_String (N) do
         if Result'Length not in 1 .. 8_192 then
            raise Invalid_Response;
         end if;
      end return;
   end Block_Signature;

   function Valid_Revision_ID (Value : String) return Boolean is
     (Value'Length in 1 .. 512 and then
        (for all C of Value => C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' | '='));

   function Safe_ID (Value : String) return Boolean renames Valid_Revision_ID;

   --  A new name beside Path. A fixed one would block every later save if a
   --  crash left its file behind.
   function Temporary_Name (Path : String) return String is
      Random : CryptoLib.Random.Random_Source;
      Bytes  : Ada.Streams.Stream_Element_Array (1 .. 16);
   begin
      CryptoLib.Random.Initialize_Production (Random);
      if CryptoLib.Random.Fill (Random, Bytes) /= CryptoLib.Errors.Ok then
         raise Invalid_Response;
      end if;
      return Path & ".new." & SHA256_Hex (From_Bytes (Bytes)) (1 .. 16);
   end Temporary_Name;

   --  Publish a complete checkpoint or verified public certificate without replacing another file.
   function Store_Exclusive (Path, Sealed : String) return Boolean is
      use GNAT.OS_Lib;
      Temp : constant String := Temporary_Name (Path);
      Output : File_Descriptor := Invalid_FD;
      Created, OK : Boolean := False;
   begin
      Output := Create_New_File (Temp, Binary);
      Created := Output /= Invalid_FD;
      if not Created then
         return False;
      end if;
      OK := Backup.Platform.Set_Permissions (Temp, 8#600#)
        and then Write (Output, Sealed'Address, Sealed'Length) = Sealed'Length;
      declare
         Closed : Boolean;
      begin
         Close (Output, Closed);
         Output := Invalid_FD;
         OK := OK and then Closed;
      end;
      if OK and then Hostkit.Fs.Move_Exclusive (Temp, Path) then
         return True;
      end if;
      Delete_File (Temp, OK);
      return False;
   exception
      when others =>
         if Output /= Invalid_FD then
            Close (Output);
         end if;
         if Created then
            Delete_File (Temp, OK);
         end if;
         return False;
   end Store_Exclusive;

   function Same_Checkpoint (Path : String; Saved : Unbounded_String) return Boolean is
      use type Ada.Directories.File_Kind;
   begin
      return not Hostkit.Fs.Is_Link (Path)
        and then Ada.Directories.Kind (Path) = Ada.Directories.Ordinary_File
        and then Ada.Directories.Size (Path) = Ada.Directories.File_Size (Length (Saved))
        and then Project_Tools.Files.Read_Raw_File (Path) = Saved;
   exception
      when others => return False;
   end Same_Checkpoint;

   --  Only called after verification and publication. Cleanup failure must
   --  not hide the confirmed revision or trigger another upload.
   function Remove_Checkpoint (Path : String; Saved : Unbounded_String) return Boolean is
   begin
      return Same_Checkpoint (Path, Saved) and then Hostkit.Fs.Delete_File (Path);
   exception
      when others => return False;
   end Remove_Checkpoint;

   generic
      with function Exchange
        (Operation : Endpoint; Session : Session_Info; Payload : String;
         Response, Diagnostic : out Unbounded_String; Resource : String := "") return SDK_Status;
   function Read_Storage_Block
     (Session : Session_Info; Resource, URL, Token, Digest : String; Index : Positive;
      Matches : not null access function (Source : J.Document; Rev : J.Node) return Boolean;
      Reply, Diagnostic : out Unbounded_String; Renew : Boolean := False) return SDK_Status;

   function Read_Storage_Block
     (Session : Session_Info; Resource, URL, Token, Digest : String; Index : Positive;
      Matches : not null access function (Source : J.Document; Rev : J.Node) return Boolean;
      Reply, Diagnostic : out Unbounded_String; Renew : Boolean := False) return SDK_Status is
      --  Keep the caller's manifest page intact when renewing one block.
      Page : J.Document;
      Result : SDK_Status;
   begin
      if not Storage_URL (URL) then
         raise Invalid_Response;
      end if;
      if not Renew then
         Result := Exchange (Storage, (others => <>), Token, Reply, Diagnostic, URL);
         if Result /= SDK_Provider_Missing then
            return Result;
         end if;
      end if;
      Result := Exchange
        (Revision, Session, "", Reply, Diagnostic, Resource & "?PageSize=1&FromBlockIndex="
         & Ada.Strings.Fixed.Trim (Index'Image, Ada.Strings.Both));
      if Result /= SDK_Ok then
         return Result;
      end if;
      Parse (Reply, Page);
      declare
         Rev : constant J.Node := Member (Page, Page.Root, "Revision");
         List : constant J.Node := Member (Page, Rev, "Blocks");
      begin
         if not Matches (Page, Rev) or else not J.Is_Present (List)
           or else Page.Kind (List) /= J.Array_Value or else Page.Length (List) /= 1
         then
            raise Invalid_Response;
         end if;
         declare
            Fresh : constant J.Node := Page.Element (List, 1);
            New_URL : constant String := Field (Page, Fresh, "BareURL");
         begin
            if not Storage_URL (New_URL) or else Number (Page, Fresh, "Index") /= Index
              or else From_Bytes (Decode_Base64 (Field (Page, Fresh, "Hash"))) /= Digest
            then
               raise Invalid_Response;
            end if;
            return Exchange (Storage, (others => <>), Field (Page, Fresh, "Token"), Reply, Diagnostic, New_URL);
         end;
      end;
   end Read_Storage_Block;

   type Address_Signers is array (Positive range <>) of PGP.Key;

   generic
      with function Exchange
        (Operation : Endpoint; Session : Session_Info; Payload : String;
         Response, Diagnostic : out Unbounded_String; Resource : String := "") return SDK_Status;
      with procedure Advance (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural);
      Parallel : Boolean;
      with function Open_Checkpoint
        (Node : PGP.Key; Message : String; Plain : out Unbounded_String) return Boolean;
   function Download
     (Doc : J.Document; File : J.Node; Node, Address_Key : PGP.Key; Signers : Address_Signers;
      ID, Email, Destination, Revision_ID : String; Item : Account;
      Resume : Boolean; Action : Drive_Action; Diagnostic : out Unbounded_String;
      Completed : in out Transfer_Report;
      Limit : Ada.Directories.File_Size := Ada.Directories.File_Size'Last) return SDK_Status;

   function Download
     (Doc : J.Document; File : J.Node; Node, Address_Key : PGP.Key; Signers : Address_Signers;
      ID, Email, Destination, Revision_ID : String; Item : Account;
      Resume : Boolean; Action : Drive_Action; Diagnostic : out Unbounded_String;
      Completed : in out Transfer_Report;
      Limit : Ada.Directories.File_Size := Ada.Directories.File_Size'Last) return SDK_Status is separate;

   function Valid_Name (Name : String) return Boolean is
     (Name'Length in 1 .. 255 and then Name not in "." | ".."
      and then Name (Name'First) /= ' ' and then Name (Name'Last) /= ' '
      and then (for all C of Name => C >= ' ' and then C not in ASCII.DEL | '/' | '\' | ':' | '*' | '?' | '"' |
                '<' | '>' | '|'));

   --  Check every component before creating the first missing folder.
   function Valid_Creation_Path (Path : String) return Boolean is
      Start : Positive := Path'First;
      Depth : Positive := 1;
   begin
      for I in Path'Range loop
         if Path (I) = '/' then
            if Depth >= 64 or else not Valid_Name (Path (Start .. I - 1)) then
               return False;
            end if;
            Depth := Depth + 1;
            Start := I + 1;
         end if;
      end loop;
      return Valid_Name (Path (Start .. Path'Last));
   end Valid_Creation_Path;

   function Inspect_Archive (Path : String) return Archive_State is
      use type Ada.Directories.File_Kind;
      State : Archive_State;
   begin
      if Path = "" or else Hostkit.Fs.Is_Link (Path)
        or else Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
      then
         return No_Archive;
      end if;
      State := (Hostkit.Metadata.Entry_Identity_Of (Path), Hostkit.Metadata.Entry_Revision_Of (Path));
      return (if State.Identity.Available and then State.Revision.Available then State else No_Archive);
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error => return No_Archive;
   end Inspect_Archive;

   function Readable_Archive (Path : String; Allow_Empty : Boolean) return Boolean is
      use GNAT.OS_Lib;
      use type Ada.Directories.File_Kind;
      FD : File_Descriptor;
   begin
      if Path = "" or else Hostkit.Fs.Is_Link (Path)
        or else Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
        or else (Upload_Block_Size (Ada.Directories.Size (Path)) = 0
                 and then (not Allow_Empty or else Ada.Directories.Size (Path) /= 0))
      then
         return False;
      end if;
      FD := Open_Read (Path, Binary);
      if FD = Invalid_FD then
         return False;
      end if;
      Close (FD);
      return True;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         return False;
   end Readable_Archive;

   function Available (Space : Quota_Info) return Long_Long_Integer is
     (Long_Long_Integer'Max (0, Space.Limit - Space.Used));

   function Fits (Space : Quota_Info; Size : Ada.Directories.File_Size) return Boolean is
     (Size > 0 and then Long_Long_Integer (Size) <= Available (Space));

   --  Proton's split-storage accounts have a separate Drive allowance.
   --  Total usage on a shared plan includes products other than Drive.
   function Read_Quota (Doc : J.Document; User : J.Node; Space : out Quota_Info) return Boolean is
      Split : constant Boolean := Doc.Has_Member (User, "MaxBaseSpace");
      Used : constant J.Node := Member (Doc, User, (if Split then "UsedDriveSpace" else "UsedSpace"));
      Limit : constant J.Node := Member (Doc, User, (if Split then "MaxDriveSpace" else "MaxSpace"));
   begin
      Space := (others => <>);
      if not J.Is_Present (Used) or else Doc.Kind (Used) /= J.Integer_Value
        or else not J.Is_Present (Limit) or else Doc.Kind (Limit) /= J.Integer_Value
        or else Doc.As_Integer (Used) < 0 or else Doc.As_Integer (Limit) < 0
      then
         return False;
      end if;
      Space := (Split, Doc.As_Integer (Used), Doc.As_Integer (Limit));
      return True;
   end Read_Quota;

   type Revision_Target is record
      ID, Base, Packet, Signature, Required_Base : Unbounded_String;
   end record;

   generic
      with function Exchange
        (Operation : Endpoint; Session : Session_Info; Payload : String;
         Response, Diagnostic : out Unbounded_String; Resource : String := "") return SDK_Status;
      with procedure Advance (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural);
      Parallel : Boolean;
      with function Can_Send return Boolean;
      with function Send_Storage
        (Operation : Endpoint; Session : Session_Info; Payload : String;
         Response, Diagnostic : out Unbounded_String; Resource : String := "") return SDK_Status;
      with function Open_Draft
        (Parent : PGP.Key; Signer : in out PGP.Key; Message : String; Plain : out Unbounded_String) return Boolean;
   function Create_Node
     (Item : Account; Parent : PGP.Key; Signer : in out PGP.Key; Parent_ID, Email, Name, Lookup, Local : String;
      Node : in out PGP.Key; Target : Revision_Target;
      Folder, Resume : Boolean; Diagnostic : out Unbounded_String;
      Completed : in out Transfer_Report; Created_ID : access Unbounded_String := null;
      Mode : Drive_Action := Upload) return SDK_Status;

   function Create_Node
     (Item : Account; Parent : PGP.Key; Signer : in out PGP.Key; Parent_ID, Email, Name, Lookup, Local : String;
      Node : in out PGP.Key; Target : Revision_Target;
      Folder, Resume : Boolean; Diagnostic : out Unbounded_String;
      Completed : in out Transfer_Report; Created_ID : access Unbounded_String := null;
      Mode : Drive_Action := Upload) return SDK_Status is separate;

   --  Serialize native session replacements and removals. A delayed request
   --  must not replace or delete a different session saved at the same path.
   function Update_Session (Path, Temp : String; Expected : Unbounded_String) return Boolean is
      use type Ada.Directories.File_Kind;
      use type Hostkit.Locks.Lock_Outcome;
      Guard : Hostkit.Locks.Lock;
      Lock_Path : constant String := Path & ".lock";
      OK : Boolean := False;
   begin
      if Length (Expected) = 0 or else Hostkit.Fs.Is_Link (Lock_Path)
        or else (Ada.Directories.Exists (Lock_Path)
                 and then Ada.Directories.Kind (Lock_Path) /= Ada.Directories.Ordinary_File)
        or else Hostkit.Locks.Acquire (Lock_Path, Hostkit.Locks.Lock_Exclusive, False, Guard) /= Hostkit.Locks.Lock_Ok
      then
         return False;
      end if;
      if not Hostkit.Fs.Is_Link (Path) and then Ada.Directories.Kind (Path) = Ada.Directories.Ordinary_File
        and then Ada.Directories.Size (Path) in 1 .. 65_536
        and then SHA256_Hex (Project_Tools.Files.Read_Raw_File (Path)) = Expected
      then
         OK := (if Temp = "" then Hostkit.Fs.Delete_File (Path) else Hostkit.Fs.Replace_File (Temp, Path));
      end if;
      Hostkit.Locks.Release (Guard);
      return OK;
   exception
      when others =>
         Hostkit.Locks.Release (Guard);
         return False;
   end Update_Session;

   function Hardware_Response
     (Doc : J.Document; Factor : J.Node; Read_Secret : not null access function (Label : String) return String;
      Authenticator : access procedure
        (RP, Client : String; Credential, Data, Signature : out Unbounded_String))
      return String is separate;

   package body Protocol is
      function Start
        (Username : String;
         Read_Secret : not null access function (Label : String) return String;
         Random : in out CryptoLib.Random.Random_Source;
         Item : out Account;
         Diagnostic : out Unbounded_String;
         Prefer : Login_Methods := (others => <>);
         Used : access Login_Methods := null) return SDK_Status
      is
         Completed : Login_Methods;
         Doc : J.Document;
         Proof : SRP.Proofs;
         Reply : Unbounded_String;
         Result : SDK_Status;
         Pending : Account;
         User : constant String := JSON_Pair ("Username", Username);

         function Login_Request (Operation : Endpoint; Payload : String) return SDK_Status is
            Status : SDK_Status := Exchange (Operation, Pending.Session, Payload, Reply, Diagnostic);
            Error : Jsonlib.Errors.Error_Info;
            Challenge_Doc : J.Document;
            Details, Methods : J.Node;
            Email, SMS, Captcha : Boolean := False;
            Verified : Session_Info := Pending.Session;
         begin
            if Status not in SDK_Ok | SDK_HTTP_Failed or else Length (Reply) = 0 then
               return Status;
            end if;
            Jsonlib.Parsers.Parse (To_String (Reply), Challenge_Doc, Error);
            if Jsonlib.Errors.Failed (Error) or else Number (Challenge_Doc, Challenge_Doc.Root, "Code") /= 9001 then
               return Status;
            end if;
            Details := Member (Challenge_Doc, Challenge_Doc.Root, "Details");
            Methods := Member (Challenge_Doc, Details, "HumanVerificationMethods");
            if not J.Is_Present (Methods) or else Challenge_Doc.Kind (Methods) /= J.Array_Value then
               raise Invalid_Response;
            end if;
            for I in 1 .. Challenge_Doc.Length (Methods) loop
               declare
                  N : constant J.Node := Challenge_Doc.Element (Methods, I);
               begin
                  if Challenge_Doc.Kind (N) /= J.String_Value then
                     raise Invalid_Response;
                  end if;
                  Email := Email or else Challenge_Doc.As_String (N) = "email";
                  Captcha := Captcha or else Challenge_Doc.As_String (N) = "captcha";
                  SMS := SMS or else Challenge_Doc.As_String (N) = "sms";
               end;
            end loop;
            if Captcha and then (Prefer.Captcha or else (not Email and then not SMS))
              and then Challenge_Doc.Has_Member (Details, "WebUrl")
            then
               declare
                  URL : constant String := Field (Challenge_Doc, Details, "WebUrl");
               begin
                  if URL'Length > 4096 or else Ada.Strings.Fixed.Index (URL, "https://verify.proton.me/") /= URL'First
                    or else (for some C of URL => C not in '!' .. '~' or else C = '\')
                  then
                     raise Invalid_Response;
                  end if;
                  declare
                     Token : String := Read_Secret ("Complete the Proton CAPTCHA at " & URL & " and enter its token");
                  begin
                     if Token'Length not in 1 .. 4096 or else (for some C of Token => C not in '!' .. '~') then
                        CryptoLib.Secure_Wipe.Wipe (Token'Address, Token'Length);
                        Diagnostic := To_Unbounded_String ("Invalid CAPTCHA verification token");
                        return SDK_Invalid_Config;
                     end if;
                     Verified.Verification_Method := To_Unbounded_String ("captcha");
                     Verified.Verification_Token := To_Unbounded_String (Token);
                     CryptoLib.Secure_Wipe.Wipe (Token'Address, Token'Length);
                     Status := Exchange (Operation, Verified, Payload, Reply, Diagnostic);
                     if Status = SDK_Ok then
                        Completed.Captcha := True;
                     end if;
                     return Status;
                  end;
               end;
            elsif not Email and then not SMS then
               Diagnostic := To_Unbounded_String ("Proton requires a verification method unavailable in this client");
               return SDK_Operations_Unavailable;
            end if;
            declare
               Method : constant String :=
                 (if Email and SMS then Read_Secret ("Proton verification method (email or sms)")
                  elsif Email then "email" else "sms");
            begin
               if Method not in "email" | "sms" then
                  Diagnostic := To_Unbounded_String ("Choose email or sms");
                  return SDK_Invalid_Config;
               end if;
               declare
                  Target : String := Read_Secret
                    (if Method = "email" then "Send a Proton verification code to email address"
                     else "Send a Proton verification code to phone number with country prefix");
               begin
                  if Target'Length not in 3 .. 254 or else (for some C of Target => C not in '!' .. '~' or else C = ':')
                    or else (if Method = "email" then Ada.Strings.Fixed.Index (Target, "@") = 0
                             else Target'Length > 16 or else Target (Target'First) /= '+'
                               or else (for some C of Target (Target'First + 1 .. Target'Last) => C not in '0' .. '9'))
                  then
                     Diagnostic := To_Unbounded_String ("Invalid verification destination");
                     return SDK_Invalid_Config;
                  end if;
                  Status := Exchange
                    (Request_Code, (others => <>),
                     "{" & JSON_Pair ("Type", Method) & ",""Destination"":{"
                     & JSON_Pair ((if Method = "email" then "Address" else "Phone"), Target) & "}}",
                     Reply, Diagnostic);
                  if Status /= SDK_Ok then
                     return Status;
                  end if;
                  Parse (Reply, Challenge_Doc);
                  if Challenge_Doc.Has_Member (Challenge_Doc.Root, "Error") then
                     raise Invalid_Response;
                  end if;
                  declare
                     Code : String := Read_Secret ("Proton verification code");
                  begin
                     if Code'Length not in 4 .. 16 or else (for some C of Code => C not in '0' .. '9') then
                        Diagnostic := To_Unbounded_String ("Expected a numeric Proton verification code");
                        return SDK_Invalid_Config;
                     end if;
                     Verified.Verification_Method := To_Unbounded_String (Method);
                     Verified.Verification_Token := To_Unbounded_String (Target & ":" & Code);
                     CryptoLib.Secure_Wipe.Wipe (Code'Address, Code'Length);
                     CryptoLib.Secure_Wipe.Wipe (Target'Address, Target'Length);
                  end;
               end;
            end;
            --  Retry only this request, once, without changing the saved session.
            return Exchange (Operation, Verified, Payload, Reply, Diagnostic);
         end Login_Request;
      begin
         Item := (others => <>);
         if Used /= null then
            Used.all := (others => <>);
         end if;
         if Username'Length not in 1 .. 320 or else (for some C of Username => C <= ' ') then
            Diagnostic := To_Unbounded_String ("Invalid Proton username");
            return SDK_Invalid_Config;
         end if;
         Result := Login_Request (Challenge, "{" & User & "}");
         if Result /= SDK_Ok then
            return Result;
         end if;
         Parse (Reply, Doc);
         if not SRP.Generate (Number (Doc, Doc.Root, "Version"), Read_Secret ("Proton password"),
                              Field (Doc, Doc.Root, "Salt"), Field (Doc, Doc.Root, "Modulus"),
                              Field (Doc, Doc.Root, "ServerEphemeral"), Random, Proof)
         then
            Diagnostic := To_Unbounded_String ("Invalid Proton SRP challenge or unsupported password");
            return SDK_Crypto_Unavailable;
         end if;
         Result := Login_Request
           (Authenticate,
            "{" & User & "," & JSON_Pair ("SRPSession", Field (Doc, Doc.Root, "SRPSession")) & ","
            & JSON_Pair ("ClientEphemeral", SRP.Client_Ephemeral (Proof)) & ","
            & JSON_Pair ("ClientProof", SRP.Client_Proof (Proof)) & ",""PersistentCookies"":0}");
         if Result /= SDK_Ok then
            return Result;
         end if;
         Parse (Reply, Doc);
         if not SRP.Accept_Server (Proof, Field (Doc, Doc.Root, "ServerProof")) then
            Diagnostic := To_Unbounded_String ("Proton server proof did not verify");
            return SDK_Provider_Missing;
         end if;
         Pending.Session.UID := To_Unbounded_String (Field (Doc, Doc.Root, "UID"));
         Pending.User_Id := To_Unbounded_String (Field (Doc, Doc.Root, "UserID"));
         Tokens (Doc, Pending.Session);
         declare
            Flags : constant Natural := Number (Doc, Member (Doc, Doc.Root, "2FA"), "Enabled");
         begin
            if Flags mod 2 = 1 and then not (Flags = 3 and then Prefer.Security_Key) then
               declare
                  Code : constant String := Read_Secret ("Proton authenticator code");
               begin
                  if Code'Length /= 6 or else (for some C of Code => C not in '0' .. '9') then
                     Diagnostic := To_Unbounded_String ("Expected a six-digit Proton authenticator code");
                     return SDK_Provider_Missing;
                  end if;
                  Result := Login_Request (Two_Factor, "{" & JSON_Pair ("TwoFactorCode", Code) & "}");
               end;
            elsif Flags in 2 | 3 then
               declare
                  Assertion : constant String :=
                    Hardware_Response (Doc, Member (Doc, Doc.Root, "2FA"), Read_Secret, Authenticator);
               begin
                  if Assertion = "" then
                     Diagnostic := To_Unbounded_String ("Proton security key unavailable or challenge rejected");
                     return SDK_Provider_Missing;
                  end if;
                  Result := Login_Request (Two_Factor, Assertion);
                  Completed.Security_Key := Result = SDK_Ok;
               end;
            elsif Flags /= 0 then
               Diagnostic := To_Unbounded_String ("This Proton account requires an unsupported second factor");
               return SDK_Provider_Missing;
            end if;
            if Flags /= 0 then
               if Result /= SDK_Ok then
                  return Result;
               end if;
               Parse (Reply, Doc);
               Tokens (Doc, Pending.Session, Optional => True);
            end if;
         end;
         Item := Pending;
         if Used /= null then
            Used.all := Completed;
         end if;
         return SDK_Ok;
      exception
         when Invalid_Response | Constraint_Error =>
            Diagnostic := To_Unbounded_String ("Invalid Proton authentication response");
            return SDK_HTTP_Failed;
      end Start;

      --  Retry only a request explicitly rejected before authorization.
      --  Network failures may have occurred after a write was accepted.
      function Authorized_Exchange
        (Operation : Endpoint; Item : in out Account; Payload : String;
         Response, Diagnostic : out Unbounded_String; Resource : String := "";
         On_Refresh : access procedure (Updated : in out Account) := null;
         Can_Retry : access function return Boolean := null) return SDK_Status
      is
         Reply : Unbounded_String;
         Doc : J.Document;
         Result : SDK_Status;
      begin
         Result := Exchange (Operation, Item.Session, Payload, Response, Diagnostic, Resource);
         if Result /= SDK_Provider_Missing then
            return Result;
         end if;
         Result := Exchange
           (Rotate, Item.Session,
            "{""ResponseType"":""token"",""GrantType"":""refresh_token"",""RedirectURI"":""https://protonmail.com"","
            & JSON_Pair ("RefreshToken", To_String (Item.Session.Refresh_Token)) & "}", Reply, Diagnostic);
         if Result /= SDK_Ok then
            return Result;
         end if;
         Parse (Reply, Doc);
         if Doc.Has_Member (Doc.Root, "Error")
           or else (Doc.Has_Member (Doc.Root, "UserID") and then Field (Doc, Doc.Root, "UserID") /= Item.User_Id)
         then
            raise Invalid_Response;
         end if;
         Tokens (Doc, Item.Session);
         Item.Rotated := True;
         if On_Refresh /= null then
            On_Refresh (Item);
         end if;
         if Can_Retry /= null and then not Can_Retry.all then
            return SDK_Invalid_Config;
         end if;
         return Exchange (Operation, Item.Session, Payload, Response, Diagnostic, Resource);
      exception
         when Invalid_Response | Constraint_Error =>
            Diagnostic := To_Unbounded_String ("Invalid Proton session refresh response");
            return SDK_HTTP_Failed;
      end Authorized_Exchange;

      function Find (Doc : J.Document; List : J.Node; ID : String := "") return J.Node is
      begin
         if not J.Is_Present (List) or else Doc.Kind (List) /= J.Array_Value then
            raise Unsupported;
         end if;
         for I in 1 .. Doc.Length (List) loop
            declare
               N : constant J.Node := Doc.Element (List, I);
            begin
               if (ID /= "" and then Field (Doc, N, "ID") = ID)
                 or else (ID = "" and then Number (Doc, N, "Primary") = 1)
               then
                  return N;
               end if;
            end;
         end loop;
         raise Unsupported;
      end Find;

      procedure Open_Child
        (Doc : J.Document; N : J.Node; Parent, Signer : PGP.Key; Child : out PGP.Key;
         Key_Name, Token_Name, Signature_Name : String)
      is
         Token : Unbounded_String;
      begin
         if not PGP.Open_Token (Parent, Armor (Doc, N, Token_Name), Token)
           or else not PGP.Verify (Signer, To_String (Token), Armor (Doc, N, Signature_Name))
           or else not PGP.Unlock (Armor (Doc, N, Key_Name), To_String (Token), Child)
         then
            raise Unsupported;
         end if;
      end Open_Child;

      function Unlock_Root
        (Item : Account; Credentials : in out Account; Drive : J.Document; Password : String;
         Diagnostic : out Unbounded_String;
         Visit : access procedure (Name : String; Folder : Boolean); Remote_Path, Destination : String;
         Resume : Boolean; Action : Drive_Action; Recursive : Boolean;
         Revision_ID : String; On_Revision : access procedure (Info : Revision_Info);
         Preview : access Sync_Plan; Preview_Base : access Unbounded_String;
         Require_Missing : Boolean; Completed : in out Transfer_Report;
         On_Refresh : access procedure (Updated : in out Account); Source : Archive_State;
         Observe : access procedure (Name, Version : String);
         Roots : J.Document; Root_Details : J.Node; Explicit_Share : Boolean;
         Signer_Email, Signer_Armor : String;
         Contributors : Contributor_Lists.Vector;
         Progress : access procedure (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural);
         Tree : access Tree_Identity)
         return SDK_Status
      is
         User_Key, Share_Key, Root_Key : PGP.Key;
         Address_Key : PGP.Key;
         --  A pinned creator occupies slot 1 and can only verify remote data.
         --  Local checkpoints always require an authenticated account key.
         Max_Address_Keys : constant := 32;
         Contributor_Offset : constant Natural := Boolean'Pos (Signer_Email /= "");
         First_Local : constant Positive := Contributor_Offset + Contributors.Last_Index + 1;
         Verifiers : Address_Signers (1 .. Max_Address_Keys + First_Local - 1);
         Local_Keys : array (Verifiers'Range) of J.Node;
         Last_Local : Natural := First_Local - 1;

         Local_Email : Unbounded_String;

         --  A creator pin applies to the share root and creator-signed
         --  descendants. Select local keys only for our own address.
         function First_Key (Claim : String) return Positive is
         begin
            if Signer_Email /= "" and then Claim = Signer_Email then
               return 1;
            elsif Claim = Local_Email and then Claim /= "" then
               return First_Local;
            end if;
            for I in 1 .. Contributors.Last_Index loop
               if Contributors (I).Email = Claim then
                  return Contributor_Offset + I;
               end if;
            end loop;
            raise Unsupported;
         end First_Key;

         function Last_Key (Claim : String) return Natural is
            First : constant Positive := First_Key (Claim);
         begin
            return (if First = First_Local then Last_Local else First);
         end Last_Key;

         function Signed_By_Address (Text, Signature, Claim : String) return Boolean is
           (for some I in First_Key (Claim) .. Last_Key (Claim) => PGP.Verify (Verifiers (I), Text, Signature));

         function Open_With
           (Keys : Address_Signers; Parent : PGP.Key; Message : String; Plain : out Unbounded_String) return Boolean
         is
         begin
            for Key of Keys loop
               if PGP.Open_Signed (Parent, Key, Message, Plain) then
                  return True;
               end if;
            end loop;
            Plain := Null_Unbounded_String;
            return False;
         end Open_With;

         function Open_Metadata
           (Parent : PGP.Key; Message : String; Plain : out Unbounded_String; Claim : String) return Boolean is
           (Open_With (Verifiers (First_Key (Claim) .. Last_Key (Claim)), Parent, Message, Plain));

         function Open_Checkpoint (Node : PGP.Key; Message : String; Plain : out Unbounded_String) return Boolean is
           (Open_With (Verifiers (First_Local .. Last_Local), Node, Message, Plain));

         procedure Open_Node (Doc : J.Document; Link : J.Node; Parent : PGP.Key; Child : out PGP.Key) is
            Password : Unbounded_String;
         begin
            if not PGP.Open_Token (Parent, Armor (Doc, Link, "NodePassphrase"), Password)
              or else not Signed_By_Address (To_String (Password), Armor (Doc, Link, "NodePassphraseSignature"),
                                             Field (Doc, Link, "SignatureEmail"))
              or else not PGP.Unlock (Armor (Doc, Link, "NodeKey"), To_String (Password), Child)
            then
               raise Unsupported;
            end if;
         end Open_Node;

         Users, Salts, Addresses : J.Document;
         Reply : Unbounded_String;
         Status : SDK_Status;
         Restoring : constant Boolean :=
           Action in Read_Only | Restore_Parts | Resume_Pinned | Inspect_Restore and then Destination /= "";
         Checkpoint : constant String :=
           Destination & (if Restoring then ".proton-restore" else ".proton-upload");
         Recovering : Boolean := False;
         Guard : Hostkit.Locks.Lock;
         Space : Quota_Info;
         Pinned_Upload : constant Boolean := Action in Recover_Upload | Inspect_Upload | Confirm_Upload;
         Syncing : constant Boolean := Pinned_Upload or else Action in Sync_File | Sync_With_Parents;
         Writing : constant Boolean := Syncing or else Action in Upload | Upload_With_Parents | New_Revision;

         Source_Changed : Boolean := False;

         function Source_Current return Boolean is
         begin
            Source_Changed := Source /= No_Archive and then Inspect_Archive (Destination) /= Source;
            return not Source_Changed;
         end Source_Current;

         --  Keep rotated credentials on the caller's account even if a later
         --  block fails. Storage endpoints use only their scoped block token.
         function Drive_Exchange
           (Operation : Endpoint; Session : Session_Info; Payload : String;
            Response, Diagnostic : out Unbounded_String; Resource : String := "") return SDK_Status is
            Mutating : constant Boolean :=
              Operation in Folder_Create | Draft | Revision_Draft | Reserve_Block | Send_Block | Commit;
         begin
            if Mutating and then not Source_Current then
               return SDK_Invalid_Config;
            elsif Operation in Storage | Send_Block then
               return Exchange (Operation, Session, Payload, Response, Diagnostic, Resource);
            end if;
            return Authorized_Exchange
              (Operation, Credentials, Payload, Response, Diagnostic, Resource, On_Refresh,
               (if Mutating then Source_Current'Access else null));
         end Drive_Exchange;

         procedure Advance (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural) is
         begin
            if Progress /= null then
               Progress (Bytes, Blocks, Count);
            end if;
         end Advance;

         --  Continue a draft with its original signer so existing and new
         --  block signatures agree with the final manifest. Only reopen the
         --  private key after its public key verifies the local checkpoint.
         function Open_Draft
           (Parent : PGP.Key; Signer : in out PGP.Key; Message : String; Plain : out Unbounded_String) return Boolean
         is
         begin
            if PGP.Open_Signed (Parent, Signer, Message, Plain) then
               return True;
            end if;
            for I in First_Local + 1 .. Last_Local loop
               if PGP.Open_Signed (Parent, Verifiers (I), Message, Plain) then
                  PGP.Clear (Signer);
                  Open_Child (Addresses, Local_Keys (I), User_Key, User_Key, Signer,
                              "PrivateKey", "Token", "Signature");
                  return True;
               end if;
            end loop;
            return False;
         end Open_Draft;

         function Fetch_File is new Download (Drive_Exchange, Advance, Concurrent_Storage, Open_Checkpoint);
         function Create is new Create_Node
           (Drive_Exchange, Advance, Concurrent_Storage, Source_Current, Exchange, Open_Draft);

         function Insufficient_Space return Boolean is
            User : constant J.Node := Member (Users, Users.Root, "User");
         begin
            if not Writing
              or else (Resume and then Ada.Directories.Exists (Checkpoint))
              or else not Read_Quota (Users, User, Space)
            then
               return False;
            end if;
            declare
               Size : constant Ada.Directories.File_Size := Ada.Directories.Size (Destination);
            begin
               if Upload_Block_Size (Size) /= 0 and then not Fits (Space, Size) then
                  Diagnostic := To_Unbounded_String
                    ("Insufficient Proton storage. Available bytes" & Available (Space)'Image);
                  return True;
               end if;
               return False;
            end;
         exception
            when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
               --  The writer reports file errors before opening a draft.
               return False;
         end Insufficient_Space;

         --  Serialize access to each upload checkpoint or restore cache.
         function Lock_Transfer (Path : String) return Boolean is
            use type Ada.Directories.File_Kind;
            use type Hostkit.Locks.Lock_Outcome;
         begin
            return not Hostkit.Fs.Is_Link (Path)
              and then (not Ada.Directories.Exists (Path)
                        or else Ada.Directories.Kind (Path) = Ada.Directories.Ordinary_File)
              and then Hostkit.Locks.Acquire (Path, Hostkit.Locks.Lock_Exclusive, False, Guard)
                = Hostkit.Locks.Lock_Ok;
         end Lock_Transfer;

         procedure Clear is
         begin
            Hostkit.Locks.Release (Guard);
            PGP.Clear (Root_Key);
            PGP.Clear (Share_Key);
            for V of Verifiers loop
               PGP.Clear (V);
            end loop;
            PGP.Clear (Address_Key);
            PGP.Clear (User_Key);
         end Clear;

         package IDs is new Ada.Containers.Indefinite_Ordered_Sets (String);
         Folders : IDs.Set;
         Move_ID, Old_Hash, Old_Parent, Move_Token : Unbounded_String;

         function Walk
           (Email, Hash_Key, Root : String; Parent : PGP.Key; Path : String; Depth : Positive;
            Prefix : String := ""; Part_Path : String := "";
            Limit : Ada.Directories.File_Size := Ada.Directories.File_Size'Last) return SDK_Status
         is
            Seen, Pending, Anchors : IDs.Set;
            Anchor, Request : Unbounded_String;
            Page, Metadata : J.Document;
            Volume : constant String := To_String (Item.Volume_Id);
            Slash : constant Natural := Ada.Strings.Fixed.Index (Path, "/");
            Wanted : constant String := (if Slash = 0 then Path else Path (Path'First .. Slash - 1));
            Lookup : constant String := HMAC_SHA256_Hex (Hash_Key, Wanted);
            Expect_File : constant Boolean := Slash = 0 and then Visit = null
              and then (Action /= Restore_Parts or else Part_Path /= "")
              and then Action not in Make_Path | Trash_Empty_Folder | Move_Folder;
            Found, Stopped : exception;
            Selected : J.Node;
            function Descend (Details : J.Node; Child_Prefix : String) return SDK_Status;

            function Create_Leaf return SDK_Status is
               Node : PGP.Key;
            begin
               if Syncing and then Revision_ID /= "" then
                  Diagnostic := To_Unbounded_String ("The required Proton file or revision is missing");
                  return SDK_Not_Found;
               elsif Syncing and then Insufficient_Space then
                  return SDK_Invalid_Config;
               elsif Preview /= null then
                  Preview.all := Create_File;
                  return SDK_Ok;
               end if;
               return Create (Item, Parent, Address_Key, Root, To_String (Local_Email), Wanted, Lookup, Destination,
                              Node, (others => <>), Action = Make_Folder, Resume, Diagnostic, Completed,
                              Mode => Action);
            end Create_Leaf;

            --  A new file draft may be invisible or already committed. Route
            --  it through upload recovery in either case. Create rechecks
            --  the signed binding against the local bytes and destination.
            function Revision_Checkpoint return Boolean is
               use type Ada.Directories.File_Kind;
               Text : Unbounded_String;
               Doc : J.Document;
            begin
               if Ada.Directories.Kind (Checkpoint) /= Ada.Directories.Ordinary_File
                 or else Ada.Directories.Size (Checkpoint) not in 1 .. 8192
                 or else not Open_Checkpoint (Parent, Project_Tools.Files.Read_Raw_File (Checkpoint), Text)
               then
                  raise Unsupported;
               end if;
               Parse (Text, Doc);
               return Doc.Has_Member (Doc.Root, "Base");
            end Revision_Checkpoint;

            function Verified_Name
              (Data : J.Document; Link : J.Node; Owner : PGP.Key; Secret : String) return Unbounded_String
            is
               Signer : constant J.Node := Member (Data, Link, "NameSignatureEmail");
               Name : Unbounded_String;
            begin
               if not Open_Metadata
                 (Owner, Armor (Data, Link, "Name"), Name,
                  (if J.Is_Present (Signer) and then Data.Kind (Signer) /= J.Null_Value
                   then Field (Data, Link, "NameSignatureEmail") else Field (Data, Link, "SignatureEmail")))
                 or else To_String (Name) in "" | "." | ".."
                 or else (for some C of To_String (Name) => C < ' ' or else C in ASCII.DEL | '/')
                 or else HMAC_SHA256_Hex (Secret, To_String (Name)) /= Field (Data, Link, "NameHash")
               then
                  raise Unsupported;
               end if;
               return Name;
            end Verified_Name;

            procedure Read_Link (Details : J.Node) is
               Link : constant J.Node := Member (Metadata, Details, "Link");
               ID : constant String := Field (Metadata, Link, "LinkID");
               Kind : constant Natural := Number (Metadata, Link, "Type");
               Name : Unbounded_String;
            begin
               if not Pending.Contains (ID) or else Kind not in 1 .. 2
                 or else Folders.Contains (ID)
                 or else Field (Metadata, Link, "ParentLinkID") /= Root
               then
                  raise Invalid_Response;
               end if;
               Pending.Delete (ID);
               if Path /= "" and then Field (Metadata, Link, "NameHash") /= Lookup then
                  return;
               end if;
               Name := Verified_Name (Metadata, Link, Parent, Hash_Key);
               if Path /= "" then
                  if Name /= Wanted then
                     raise Invalid_Response;
                  elsif Slash = 0 and then (Require_Missing or else Length (Move_ID) > 0) then
                     Diagnostic := To_Unbounded_String ("Proton destination already exists. Preview the archive again");
                     Status := SDK_Invalid_Config;
                     raise Stopped;
                  elsif not (Slash = 0 and then Action = Share_Node) and then Expect_File /= (Kind = 2) then
                     Diagnostic := To_Unbounded_String
                       (if Kind = 2 then "Expected a Proton folder at this path" else "Expected a Proton file");
                     Status := SDK_Invalid_Config;
                     raise Stopped;
                  end if;
                  Selected := Details;
                  raise Found;
               end if;
               if Observe /= null then
                  if Kind = 1 then
                     Observe (Prefix & To_String (Name), "/" & ID);
                  else
                     declare
                        File : constant J.Node := Member (Metadata, Details, "File");
                        Active : constant J.Node := Member (Metadata, File, "ActiveRevision");
                        Version : constant String := Field (Metadata, Active, "RevisionID");
                     begin
                        if not Safe_ID (Version) or else Field (Metadata, Active, "SignatureEmail") /= Email then
                           raise Unsupported;
                        end if;
                        Observe (Prefix & To_String (Name), Version & "/" & ID);
                     end;
                  end if;
               else
                  Visit (Prefix & To_String (Name), Kind = 1);
               end if;
               if Recursive and then Kind = 1 then
                  Status := Descend (Details, Prefix & To_String (Name) & "/");
                  if Status /= SDK_Ok then
                     raise Stopped;
                  end if;
               end if;
            end Read_Link;

            procedure Fetch_Links (Payload : String) is
            begin
               Status := Drive_Exchange (Links, Item.Session, Payload, Reply, Diagnostic, Volume & "/links");
               if Status /= SDK_Ok then
                  raise Stopped;
               end if;
               Parse (Reply, Metadata);
               declare
                  Items : constant J.Node := Member (Metadata, Metadata.Root, "Links");
               begin
                  if not J.Is_Present (Items) or else Metadata.Kind (Items) /= J.Array_Value
                    or else Metadata.Length (Items) /= Natural (Pending.Length)
                  then
                     raise Invalid_Response;
                  end if;
                  for Index in 1 .. Metadata.Length (Items) loop
                     Read_Link (Metadata.Element (Items, Index));
                  end loop;
               end;
            end Fetch_Links;

            function Batch (Op : Endpoint; ID, Payload, Resource : String) return SDK_Status is
               Reply_Doc : J.Document;
               Result : constant SDK_Status := Drive_Exchange
                 (Op, Item.Session, Payload, Reply, Diagnostic, Volume & Resource);
            begin
               if Result /= SDK_Ok then
                  return Result;
               end if;
               Parse (Reply, Reply_Doc, Expected => 1001);
               declare
                  List : constant J.Node := Member (Reply_Doc, Reply_Doc.Root, "Responses");
               begin
                  if not J.Is_Present (List) or else Reply_Doc.Kind (List) /= J.Array_Value
                    or else Reply_Doc.Length (List) /= 1
                  then
                     raise Invalid_Response;
                  end if;
                  declare
                     N : constant J.Node := Reply_Doc.Element (List, 1);
                     Outcome : constant J.Node := Member (Reply_Doc, N, "Response");
                  begin
                     if Field (Reply_Doc, N, "LinkID") /= ID or else Number (Reply_Doc, Outcome, "Code") /= 1000
                       or else Reply_Doc.Has_Member (Outcome, "Error")
                     then
                        raise Invalid_Response;
                     end if;
                  end;
               end;
               Completed.Link_ID := To_Unbounded_String (ID);
               return SDK_Ok;
            exception
               when Invalid_Response | Constraint_Error =>
                  Diagnostic := To_Unbounded_String ("Proton did not confirm the requested file operation");
                  return SDK_HTTP_Failed;
            end Batch;

            function Trash (ID : String) return SDK_Status is
              (Batch (Trash_Link, ID, "{""LinkIDs"":[""" & ID & """]}", "/trash_multiple"));

            function Trash_Label (ID : String) return String is
               Chain : IDs.Set;
               Keys : array (1 .. 64) of PGP.Key;
               Secret : Unbounded_String := To_Unbounded_String (Hash_Key);
               Label : Unbounded_String;
               Error : Unbounded_String;

               procedure Resolve (Current : String; Level : Positive) is
                  Data : J.Document;
                  Response : Unbounded_String;
                  List, Details, Link : J.Node;
                  Parent_ID : Unbounded_String;
                  procedure Verify_Item (Owner : PGP.Key) is
                  begin
                     Label := Verified_Name (Data, Link, Owner, To_String (Secret));
                     if Level > 1 then
                        if Number (Data, Link, "Type") /= 1 then
                           raise Invalid_Response;
                        end if;
                        Open_Node (Data, Link, Owner, Keys (Level));
                        declare
                           Folder : constant J.Node := Member (Data, Details, "Folder");
                           Message : constant String := Armor (Data, Folder, "NodeHashKey");
                        begin
                           if not PGP.Open_Signed (Keys (Level), Keys (Level), Message, Secret)
                             and then not Open_Metadata (Keys (Level), Message, Secret, Email)
                           then
                              raise Unsupported;
                           end if;
                        end;
                     end if;
                  end Verify_Item;
               begin
                  if Level > Keys'Last or else not Safe_ID (Current) or else Current = Root
                    or else Chain.Contains (Current)
                  then
                     raise Invalid_Response;
                  end if;
                  Chain.Insert (Current);
                  if Drive_Exchange (Links, Item.Session, "{""LinkIDs"":[""" & Current & """]}", Response,
                                     Error, Volume & "/links") /= SDK_Ok
                  then
                     raise Unsupported;
                  end if;
                  Parse (Response, Data);
                  List := Member (Data, Data.Root, "Links");
                  if not J.Is_Present (List) or else Data.Kind (List) /= J.Array_Value or else Data.Length (List) /= 1
                  then
                     raise Invalid_Response;
                  end if;
                  Details := Data.Element (List, 1);
                  Link := Member (Data, Details, "Link");
                  if Field (Data, Link, "LinkID") /= Current then
                     raise Invalid_Response;
                  end if;
                  Parent_ID := To_Unbounded_String (Field (Data, Link, "ParentLinkID"));
                  if Parent_ID = Root then
                     Verify_Item (Parent);
                  else
                     Resolve (To_String (Parent_ID), Level + 1);
                     Verify_Item (Keys (Level + 1));
                     PGP.Clear (Keys (Level + 1));
                  end if;
               end Resolve;
            begin
               Resolve (ID, 1);
               return ID & " " & To_String (Label);
            exception
               when Invalid_Response | Unsupported | Constraint_Error =>
                  for Key of Keys loop
                     PGP.Clear (Key);
                  end loop;
                  return ID;
            end Trash_Label;

            function Browse_Trash return SDK_Status is
               Index : Natural := 0;
               Count : Natural;
               Result : SDK_Status;
            begin
               loop
                  Result := Drive_Exchange
                    (Trash_Page, Item.Session, "", Reply, Diagnostic, Volume & "/trash?pageSize=500&page="
                     & Ada.Strings.Fixed.Trim (Index'Image, Ada.Strings.Both));
                  if Result /= SDK_Ok then
                     return Result;
                  end if;
                  Parse (Reply, Page);
                  Count := 0;
                  declare
                     Shares : constant J.Node := Member (Page, Page.Root, "Trash");
                  begin
                     if not J.Is_Present (Shares) or else Page.Kind (Shares) /= J.Array_Value then
                        raise Invalid_Response;
                     end if;
                     for I in 1 .. Page.Length (Shares) loop
                        declare
                           Share : constant J.Node := Page.Element (Shares, I);
                           List : constant J.Node := Member (Page, Share, "LinkIDs");
                           Own : constant Boolean := Field (Page, Share, "ShareID") = To_String (Item.Share_Id);
                        begin
                           if not J.Is_Present (List) or else Page.Kind (List) /= J.Array_Value then
                              raise Invalid_Response;
                           end if;
                           Count := Count + Page.Length (List);
                           for K in 1 .. Page.Length (List) loop
                              declare
                                 ID : constant String := Page.As_String (Page.Element (List, K));
                              begin
                                 if not Safe_ID (ID) or else Seen.Contains (ID) then
                                    raise Invalid_Response;
                                 end if;
                                 Seen.Insert (ID);
                                 if Own and then Action = List_Trash then
                                    Visit (ID, False);
                                 elsif Own and then Action = List_Trash_Names then
                                    Visit (Trash_Label (ID), False);
                                 elsif Own and then ID = Path then
                                    return Batch (Delete_Link, ID, "{""LinkIDs"":[""" & ID & """]}",
                                                  "/trash/delete_multiple");
                                 end if;
                              end;
                           end loop;
                        end;
                     end loop;
                  end;
                  exit when Count < 500;
                  Index := Index + 1;
               end loop;
               if Action = Delete_Trash then
                  Diagnostic := To_Unbounded_String ("Link ID absent from My Files Trash");
                  return SDK_Not_Found;
               end if;
               return SDK_Ok;
            end Browse_Trash;

            function Relocate return SDK_Status is
               package W renames PGP.Writer;
               Random : CryptoLib.Random.Random_Source;
               Check : Unbounded_String;
            begin
               CryptoLib.Random.Initialize_Production (Random);
               declare
                  Name : constant String := W.Seal (Random, Parent, Address_Key, Wanted);
                  Fields : constant String := JSON_Pair ("Name", Name) & "," & JSON_Pair ("Hash", Lookup)
                    & "," & JSON_Pair ("OriginalHash", To_String (Old_Hash));
                  Signer : constant String := JSON_Pair ("NameSignatureEmail", Email);
                  ID : constant String := To_String (Move_ID);
                  Result : SDK_Status;
               begin
                  if not PGP.Open_Signed (Parent, Address_Key, Name, Check) or else Check /= Wanted then
                     raise Unsupported;
                  elsif Old_Parent = Root then
                     Result := Drive_Exchange
                       (Rename_Link, Item.Session, "{" & Fields & "," & Signer & ",""MIMEType"":null}",
                        Reply, Diagnostic, Volume & "/links/" & ID & "/rename");
                     if Result = SDK_Ok then
                        Parse (Reply, Page);
                     end if;
                     return Result;
                  end if;
                  declare
                     Token : constant String := W.Enclose (Random, Parent, To_String (Move_Token));
                  begin
                     if not PGP.Open_Token (Parent, Token, Check) or else Check /= Move_Token then
                        raise Unsupported;
                     end if;
                     return Batch
                       (Move_Link, ID, "{" & JSON_Pair ("ParentLinkID", Root) & "," & Signer & ","
                        & JSON_Pair ("SignatureEmail", Email) & ",""Links"":[{" & JSON_Pair ("LinkID", ID)
                        & "," & Fields & "," & JSON_Pair ("NodePassphrase", Token) & ","
                        & JSON_Pair ("NodePassphraseSignature", W.Sign (Address_Key, To_String (Move_Token)))
                        & "}]}", "/links/move-multiple");
                  end;
               end;
            end Relocate;

            function History (ID : String; File : J.Node) return SDK_Status is
               Current : constant String := Field (Metadata, Member (Metadata, File, "ActiveRevision"), "RevisionID");
               Doc : J.Document;
               Versions : IDs.Set;
               package Rows is new Ada.Containers.Vectors (Positive, Revision_Info);
               Entries : Rows.Vector;
               Result : constant SDK_Status := Drive_Exchange
                 (Revision, Item.Session, "", Reply, Diagnostic, Volume & "/files/" & ID & "/revisions");
            begin
               if Result /= SDK_Ok then
                  return Result;
               end if;
               Parse (Reply, Doc);
               declare
                  List : constant J.Node := Member (Doc, Doc.Root, "Revisions");
               begin
                  if not J.Is_Present (List) or else Doc.Kind (List) /= J.Array_Value then
                     raise Invalid_Response;
                  end if;
                  for I in 1 .. Doc.Length (List) loop
                     declare
                        Rev : constant J.Node := Doc.Element (List, I);
                        Version : constant String := Field (Doc, Rev, "ID");
                        State : constant Natural := Number (Doc, Rev, "State");
                     begin
                        if not Safe_ID (Version) or else Versions.Contains (Version) or else State > 2
                          or else (State = 1) /= (Version = Current)
                        then
                           raise Invalid_Response;
                        end if;
                        Versions.Insert (Version);
                        if State /= 0 then
                           declare
                              Timestamp : constant J.Node := Member (Doc, Rev, "CreateTime");
                              Bytes : constant J.Node := Member (Doc, Rev, "Size");
                              Created : Long_Long_Integer := -1;
                           begin
                              if J.Is_Present (Timestamp) and then Doc.Kind (Timestamp) /= J.Null_Value then
                                 if Doc.Kind (Timestamp) /= J.Integer_Value or else Doc.As_Integer (Timestamp) < 0 then
                                    raise Invalid_Response;
                                 end if;
                                 Created := Doc.As_Integer (Timestamp);
                              end if;
                              if not J.Is_Present (Bytes) or else Doc.Kind (Bytes) /= J.Integer_Value
                                or else Doc.As_Integer (Bytes) < 0
                              then
                                 raise Invalid_Response;
                              end if;
                              Entries.Append (Revision_Info'(To_Unbounded_String (Version), State = 1,
                                                            Created, Doc.As_Integer (Bytes)));
                           end;
                        end if;
                     end;
                  end loop;
               end;
               if not Versions.Contains (Current) then
                  raise Invalid_Response;
               end if;
               for Entry_Info of Entries loop
                  On_Revision (Entry_Info);
               end loop;
               return SDK_Ok;
            exception
               when Invalid_Response | Constraint_Error =>
                  Diagnostic := To_Unbounded_String ("Invalid or inconsistent Proton revision history");
                  return SDK_HTTP_Failed;
            end History;

            function Descend (Details : J.Node; Child_Prefix : String) return SDK_Status is
               Link : constant J.Node := Member (Metadata, Details, "Link");
               ID : constant String := Field (Metadata, Link, "LinkID");
               Child : PGP.Key;
               Result : SDK_Status;
            begin
               Open_Node (Metadata, Link, Parent, Child);
               if Tree /= null and then Depth = Tree.Depth then
                  declare
                     Fingerprint : constant String := SHA256_Hex (ID);
                  begin
                     if Length (Tree.Folder) > 0 and then Tree.Folder /= Fingerprint then
                        PGP.Clear (Child);
                        Diagnostic := To_Unbounded_String ("Proton sync folder identity changed");
                        return SDK_Invalid_Config;
                     end if;
                     Tree.Folder := To_Unbounded_String (Fingerprint);
                  end;
               end if;
               if Slash = 0 and then Action = Share_Node then
                  declare
                     Random : CryptoLib.Random.Random_Source;
                     Material : PGP.Writer.Node_Data;
                     Name_Key, Pass_Key, Data : Unbounded_String;
                     Response : J.Document;
                  begin
                     CryptoLib.Random.Initialize_Production (Random);
                     PGP.Writer.Share_Material
                       (Random, Parent, Child, Address_Key, Armor (Metadata, Link, "Name"),
                        Armor (Metadata, Link, "NodePassphrase"), Material, Name_Key, Pass_Key);
                     Result := Drive_Exchange
                       (Create_Share, Item.Session,
                        "{" & JSON_Pair ("RootLinkID", ID) & ","
                        & JSON_Pair ("AddressID", To_String (Item.Session.Address_Id)) & ",""Name"":""New Share"","
                        & JSON_Pair ("ShareKey", To_String (Material.Private_Key)) & ","
                        & JSON_Pair ("SharePassphrase", To_String (Material.Token)) & ","
                        & JSON_Pair ("SharePassphraseSignature", To_String (Material.Token_Signature)) & ","
                        & JSON_Pair ("PassphraseKeyPacket", To_String (Pass_Key)) & ","
                        & JSON_Pair ("NameKeyPacket", To_String (Name_Key)) & "}",
                        Data, Diagnostic, Volume & "/shares");
                     if Result = SDK_Ok then
                        Parse (Data, Response);
                        Completed.Share_ID := To_Unbounded_String
                          (Field (Response, Member (Response, Response.Root, "Share"), "ID"));
                        if not Safe_ID (To_String (Completed.Share_ID))
                          or else Response.Has_Member (Response.Root, "Error")
                        then
                           raise Invalid_Response;
                        end if;
                        Result := Drive_Exchange
                          (Share_Details, Item.Session, "", Data, Diagnostic, To_String (Completed.Share_ID));
                        if Result = SDK_Ok then
                           Parse (Data, Response);
                           if Field (Response, Response.Root, "ShareID") /= Completed.Share_ID
                             or else Field (Response, Response.Root, "LinkID") /= ID
                             or else Field (Response, Response.Root, "VolumeID") /= Volume
                             or else Field (Response, Response.Root, "AddressID") /= Item.Session.Address_Id
                             or else Field (Response, Response.Root, "Creator") /= Email
                             or else Armor (Response, Response.Root, "Key") /= Material.Private_Key
                           then
                              raise Invalid_Response;
                           end if;
                        end if;
                     end if;
                  exception
                     when Invalid_Response | Constraint_Error =>
                        Diagnostic := To_Unbounded_String ("Share not confirmed. Check shares before retrying");
                        Result := SDK_HTTP_Failed;
                  end;
               elsif Slash = 0 and then Action in Move_File | Move_Folder then
                  if not Safe_ID (ID)
                    or else not PGP.Open_Token (Parent, Armor (Metadata, Link, "NodePassphrase"), Move_Token)
                  then
                     raise Unsupported;
                  end if;
                  if Action = Move_Folder and then Revision_ID /= "" and then ID /= Revision_ID then
                     Diagnostic := To_Unbounded_String ("Proton folder changed before rename");
                     PGP.Clear (Child);
                     return SDK_Invalid_Config;
                  elsif Action = Move_File and then Revision_ID /= "" then
                     declare
                        File : constant J.Node := Member (Metadata, Details, "File");
                        Active : constant J.Node := Member (Metadata, File, "ActiveRevision");
                     begin
                        if Field (Metadata, Active, "RevisionID") /= Revision_ID
                          or else Field (Metadata, Active, "SignatureEmail") /= Email
                        then
                           Diagnostic := To_Unbounded_String ("Proton file changed before rename");
                           PGP.Clear (Child);
                           return SDK_Invalid_Config;
                        end if;
                     end;
                  end if;
                  Move_ID := To_Unbounded_String (ID);
                  Old_Hash := To_Unbounded_String (Lookup);
                  Old_Parent := To_Unbounded_String (Root);
                  Result := SDK_Ok;
               elsif Slash = 0 and then Action = Trash_Empty_Folder then
                  if ID /= Revision_ID then
                     Diagnostic := To_Unbounded_String ("Proton folder identity changed");
                     Result := SDK_Invalid_Config;
                  else
                     Result := Drive_Exchange
                       (Children, Item.Session, "", Reply, Diagnostic, Volume & "/folders/" & ID & "/children");
                     if Result = SDK_Ok then
                        Parse (Reply, Page);
                        declare
                           List : constant J.Node := Member (Page, Page.Root, "LinkIDs");
                           More : constant J.Node := Member (Page, Page.Root, "More");
                        begin
                           if not J.Is_Present (List) or else Page.Kind (List) /= J.Array_Value
                             or else not J.Is_Present (More) or else Page.Kind (More) /= J.Boolean_Value
                           then
                              raise Invalid_Response;
                           elsif Page.Length (List) /= 0 or else Page.As_Boolean (More) then
                              Diagnostic := To_Unbounded_String ("Proton folder is no longer empty");
                              Result := SDK_Invalid_Config;
                           else
                              Result := Trash (ID);
                           end if;
                        end;
                     end if;
                  end if;
               elsif Slash = 0 and then Action in Trash_File | Inspect_Trash then
                  if Action = Trash_File and then Revision_ID = "" then
                     Result := Trash (ID);
                  else
                     declare
                        File : constant J.Node := Member (Metadata, Details, "File");
                        Active : constant J.Node := Member (Metadata, File, "ActiveRevision");
                        Base : constant String := Field (Metadata, Active, "RevisionID");
                     begin
                        if not Safe_ID (Base) or else Field (Metadata, Active, "SignatureEmail") /= Email then
                           raise Unsupported;
                        elsif Revision_ID /= "" and then Base /= Revision_ID then
                           Diagnostic := To_Unbounded_String ("Proton revision changed. Preview the file again");
                           Result := SDK_Invalid_Config;
                        elsif Action = Inspect_Trash then
                           Completed := (Outcome => Trash_Inspected, Revision_ID => To_Unbounded_String (Base),
                                         others => <>);
                           Result := SDK_Ok;
                        else
                           --  Drive accepts only link IDs here, so this check cannot be atomic.
                           Result := Trash (ID);
                        end if;
                     end;
                  end if;
               elsif Slash = 0 and then (Action = New_Revision or else Syncing) then
                  declare
                     File : constant J.Node := Member (Metadata, Details, "File");
                     Active : constant J.Node := Member (Metadata, File, "ActiveRevision");
                     Base : constant String := Field (Metadata, Active, "RevisionID");
                     Author : constant String := Field (Metadata, Active, "SignatureEmail");
                     Author_Key : constant Positive := First_Key (Author);
                     Compare_First : constant Boolean := Syncing and then not Recovering;
                     Target : constant Revision_Target :=
                       (To_Unbounded_String (ID), To_Unbounded_String (Base),
                        To_Unbounded_String (Field (Metadata, File, "ContentKeyPacket")),
                        To_Unbounded_String (Armor (Metadata, File, "ContentKeyPacketSignature")),
                        To_Unbounded_String (Revision_ID));
                  begin
                     if not Safe_ID (ID) or else not Safe_ID (Base) then
                        raise Unsupported;
                     end if;
                     Result := SDK_Ok;
                     if Compare_First and then Revision_ID /= "" and then Base /= Revision_ID then
                        Diagnostic := To_Unbounded_String ("Proton revision changed. Preview the archive again");
                        Result := SDK_Invalid_Config;
                     elsif Compare_First then
                        Result := Fetch_File
                          (Metadata, File, Child, Address_Key, Verifiers (Author_Key .. Last_Key (Author)),
                           ID, Author, Destination, "", Item, False, Verify_File, Diagnostic, Completed);
                     end if;
                     if Compare_First and then Result in SDK_Ok | SDK_Content_Mismatch and then not Source_Current then
                        Result := SDK_Invalid_Config;
                     elsif not Compare_First or else Result = SDK_Content_Mismatch then
                        if Syncing and then Insufficient_Space then
                           Result := SDK_Invalid_Config;
                        elsif Preview /= null then
                           Preview.all := Add_Revision;
                           Diagnostic := Null_Unbounded_String;
                           Result := SDK_Ok;
                        else
                           Result := Create (Item, Parent, Address_Key, Root, To_String (Local_Email), Wanted, Lookup,
                                             Destination,
                                             Child, Target, False, Resume, Diagnostic, Completed, Mode => Action);
                        end if;
                     elsif Result = SDK_Ok and then Preview /= null then
                        Preview.all := Unchanged;
                     end if;
                     if Result = SDK_Ok and then Preview_Base /= null then
                        Preview_Base.all := Target.Base;
                     end if;
                  end;
               elsif Expect_File and then On_Revision /= null then
                  Result := History (ID, Member (Metadata, Details, "File"));
               elsif Expect_File then
                  declare
                     File : constant J.Node := Member (Metadata, Details, "File");
                     Author : constant String :=
                       (if not Explicit_Share then Email
                        else Field (Metadata, Member (Metadata, File, "ActiveRevision"), "SignatureEmail"));
                  begin
                     Result := Fetch_File
                       (Metadata, File, Child, Address_Key, Verifiers (First_Key (Author) .. Last_Key (Author)),
                        ID, Author, (if Part_Path = "" then Destination else Part_Path),
                        Revision_ID, Item, Resume, Action, Diagnostic, Completed, Limit);
                  end;
               else
                  declare
                     Folder : constant J.Node := Member (Metadata, Details, "Folder");
                     Message : constant String := Armor (Metadata, Folder, "NodeHashKey");
                     Secret : Unbounded_String;
                  begin
                     if not PGP.Open_Signed (Child, Child, Message, Secret)
                       and then not Open_Metadata (Child, Message, Secret, Field (Metadata, Link, "SignatureEmail"))
                     then
                        raise Unsupported;
                     end if;
                     if Slash = 0 and then Action = Restore_Parts then
                        declare
                           function Fetch (Leaf, Output : String; Bound : Ada.Directories.File_Size)
                             return SDK_Status
                           is
                              Code : constant SDK_Status :=
                                Walk (Email, To_String (Secret), ID, Child, Leaf, Depth + 1,
                                      Part_Path => Output, Limit => Bound);
                           begin
                              --  Siblings share the same verified folder. Keep all ancestor guards.
                              Folders.Exclude (ID);
                              return Code;
                           end Fetch;
                        begin
                           Result := Multipart.Restore (Destination, Fetch'Access, Diagnostic);
                           Completed := (Outcome => (if Result = SDK_Ok then Downloaded else No_Transfer),
                                         others => <>);
                        end;
                     elsif Slash = 0 and then Action = Make_Path then
                        Result := SDK_Ok;
                     else
                        Result := Walk (Email, To_String (Secret), ID, Child,
                                        (if Slash = 0 then "" else Path (Slash + 1 .. Path'Last)),
                                        Depth + 1, Child_Prefix);
                     end if;
                  end;
               end if;
               PGP.Clear (Child);
               return Result;
            exception
               when others =>
                  PGP.Clear (Child);
                  raise;
            end Descend;
         begin
            if not Safe_ID (Volume) or else not Safe_ID (Root) or else Depth > 64
              or else (Path /= "" and then (Wanted in "" | "." | ".." or else Slash = Path'Last))
              or else (for some C of Wanted => C < ' ' or else C = ASCII.DEL)
            then
               raise Invalid_Response;
            end if;
            --  Reject back edges before a recursive listing emits the name.
            if Action in List_Trash | List_Trash_Names | Delete_Trash then
               return Browse_Trash;
            elsif Action = Restore_Trash then
               return Batch (Restore_Link, Path, "{""LinkIDs"":[""" & Path & """]}", "/trash/restore_multiple");
            end if;
            if Action = Move_Folder and then Move_ID = Root then
               Diagnostic := To_Unbounded_String ("Cannot move a folder inside itself");
               return SDK_Invalid_Config;
            end if;
            Folders.Insert (Root);
            if Slash = 0 and then Action in Upload | Upload_With_Parents | Make_Folder then
               return Create_Leaf;
            elsif Slash = 0 and then Recovering then
               if not Revision_Checkpoint then
                  return Create_Leaf;
               elsif Require_Missing then
                  Diagnostic := To_Unbounded_String ("Cannot resume a revision with --if-missing");
                  return SDK_Invalid_Config;
               end if;
            end if;
            loop
               Status := Drive_Exchange
                 (Children, Item.Session, "", Reply, Diagnostic, Volume & "/folders/" & Root & "/children"
                  & (if Length (Anchor) = 0 then "" else "?AnchorID=" & To_String (Anchor)));
               if Status /= SDK_Ok then
                  return Status;
               end if;
               Parse (Reply, Page);
               declare
                  List : constant J.Node := Member (Page, Page.Root, "LinkIDs");
                  More : constant J.Node := Member (Page, Page.Root, "More");
               begin
                  if not J.Is_Present (List) or else Page.Kind (List) /= J.Array_Value
                    or else not J.Is_Present (More) or else Page.Kind (More) /= J.Boolean_Value
                  then
                     raise Invalid_Response;
                  end if;
                  for I in 1 .. Page.Length (List) loop
                     declare
                        N : constant J.Node := Page.Element (List, I);
                     begin
                        if Page.Kind (N) /= J.String_Value or else not Safe_ID (Page.As_String (N))
                          or else Seen.Contains (Page.As_String (N))
                        then
                           raise Invalid_Response;
                        end if;
                        Seen.Insert (Page.As_String (N));
                        Pending.Insert (Page.As_String (N));
                        if I mod 20 = 1 then
                           Request := To_Unbounded_String ("{""LinkIDs"":[");
                        else
                           Append (Request, ',');
                        end if;
                        Append (Request, '"' & Page.As_String (N) & '"');
                     end;
                     if I mod 20 = 0 or else I = Page.Length (List) then
                        Fetch_Links (To_String (Request) & "]}");
                     end if;
                  end loop;
                  exit when not Page.As_Boolean (More);
                  Anchor := To_Unbounded_String (Field (Page, Page.Root, "AnchorID"));
                  if not Safe_ID (To_String (Anchor)) or else Anchors.Contains (To_String (Anchor)) then
                     raise Invalid_Response;
                  end if;
                  Anchors.Insert (To_String (Anchor));
               end;
            end loop;
            if Slash = 0 and then Length (Move_ID) > 0 then
               return Relocate;
            elsif Slash = 0 and then Syncing then
               if Recovering then
                  Diagnostic := To_Unbounded_String ("Cannot resume because the original Proton file is missing");
                  return SDK_Not_Found;
               end if;
               return Create_Leaf;
            elsif Action in Make_Path | Upload_With_Parents | Sync_With_Parents then
               if Tree /= null and then Depth <= Tree.Depth and then Length (Tree.Folder) > 0 then
                  Diagnostic := To_Unbounded_String ("Bound Proton sync folder is missing");
                  return SDK_Invalid_Config;
               end if;
               if Resume and then Ada.Directories.Exists (Checkpoint) then
                  Diagnostic := To_Unbounded_String ("Cannot resume because the original Proton folder is missing");
                  return SDK_Not_Found;
               elsif Syncing and then Insufficient_Space then
                  return SDK_Invalid_Config;
               elsif Preview /= null then
                  Preview.all := Create_Path_And_File;
                  return SDK_Ok;
               end if;
               --  Reopen newly created folders through the same authenticated
               --  metadata path used for existing folders.
               declare
                  Node : PGP.Key;
                  ID : aliased Unbounded_String;
               begin
                  Status := Create (Item, Parent, Address_Key, Root, To_String (Local_Email), Wanted, Lookup, "",
                                    Node, (others => <>), True, False, Diagnostic, Completed, ID'Access);
                  if Status /= SDK_Ok then
                     return Status;
                  end if;
                  if Seen.Contains (To_String (ID)) or else Folders.Contains (To_String (ID)) then
                     raise Invalid_Response;
                  end if;
                  Pending.Insert (To_String (ID));
                  Fetch_Links ("{""LinkIDs"":[""" & To_String (ID) & """]}");
                  --  Only a verified match raises Found.
                  raise Invalid_Response;
               end;
            elsif Path /= "" then
               Diagnostic := To_Unbounded_String ("Requested Proton Drive path was not found");
               return SDK_Not_Found;
            end if;
            return SDK_Ok;
         exception
            when Found => return Descend (Selected, "");
            when Stopped => return Status;
         end Walk;
      begin
         for Operation in User_Keys .. Address_Keys loop
            Status := Drive_Exchange (Operation, Item.Session, "", Reply, Diagnostic);
            if Status /= SDK_Ok then
               return Status;
            end if;
            case Operation is
               when User_Keys => Parse (Reply, Users);
               when Key_Salts => Parse (Reply, Salts);
               when Address_Keys => Parse (Reply, Addresses);
            end case;
         end loop;
         declare
            User : constant J.Node := Member (Users, Users.Root, "User");
            Key_List : constant J.Node := Member (Users, User, "Keys");
            Primary : constant J.Node := Find (Users, Key_List);
            Allow_Older : constant Boolean :=
              Action in Read_Only | Restore_Parts | Verify_File | Resume_Pinned | Inspect_Restore | List_Trash_Names;
            Address : constant J.Node := Find (Addresses, Member (Addresses, Addresses.Root, "Addresses"),
                                               To_String (Item.Session.Address_Id));
            Address_Keys_List : constant J.Node := Member (Addresses, Address, "Keys");
            Address_Primary : constant J.Node := Find (Addresses, Address_Keys_List);
            Share : constant J.Node := (if Explicit_Share then Drive.Root else Member (Drive, Drive.Root, "Share"));
            Link : constant J.Node := Member (Roots, Root_Details, "Link");
            Email : constant String :=
              (if Signer_Email /= "" then Signer_Email else Field (Addresses, Address, "Email"));

            function Try_User (Key : J.Node) return Boolean is
               Salt : J.Node;
               Secret : Unbounded_String;
               Have_Recipient : Boolean := False;

               --  Reads retain the recipient for local checkpoints. Writes
               --  retain the primary signer even if an older key opens the share.
               procedure Consider (Candidate : J.Node; Receiver : out PGP.Key) is
               begin
                  if Addresses.Has_Member (Candidate, "Active")
                    and then Number (Addresses, Candidate, "Active") /= 1
                  then
                     return;
                  end if;
                  Open_Child (Addresses, Candidate, User_Key, User_Key, Receiver,
                              "PrivateKey", "Token", "Signature");
                  PGP.Copy_Verifier (Receiver, Verifiers (Last_Local + 1));
                  Last_Local := Last_Local + 1;
                  Local_Keys (Last_Local) := Candidate;
                  if not Have_Recipient then
                     Have_Recipient := PGP.Open_Token (Receiver, Armor (Drive, Share, "Passphrase"), Secret);
                  end if;
               exception
                  when Unsupported => PGP.Clear (Receiver);
               end Consider;

               procedure Try_Secondary (Candidate : J.Node) is
                  Spare : PGP.Key;
               begin
                  if Have_Recipient or else not Allow_Older then
                     Consider (Candidate, Spare);
                     PGP.Clear (Spare);
                  else
                     PGP.Clear (Address_Key);
                     Consider (Candidate, Address_Key);
                  end if;
               exception
                  when others =>
                     PGP.Clear (Spare);
                     raise;
               end Try_Secondary;
            begin
               --  Never combine candidates authenticated by different user keys.
               Last_Local := First_Local - 1;
               PGP.Clear (User_Key);
               PGP.Clear (Address_Key);
               if Users.Has_Member (Key, "Active") and then Number (Users, Key, "Active") /= 1 then
                  return False;
               end if;
               Salt := Find (Salts, Member (Salts, Salts.Root, "KeySalts"), Field (Users, Key, "ID"));
               if not PGP.Unlock (Armor (Users, Key, "PrivateKey"),
                                  SRP.Key_Password (Password, Field (Salts, Salt, "KeySalt")), User_Key)
               then
                  return False;
               end if;
               Consider (Address_Primary, Address_Key);
               if not Allow_Older and then Last_Local < First_Local then
                  return False;
               end if;
               if Addresses.Length (Address_Keys_List) <= Max_Address_Keys then
                  for I in 1 .. Addresses.Length (Address_Keys_List) loop
                     declare
                        Candidate : constant J.Node := Addresses.Element (Address_Keys_List, I);
                     begin
                        if Number (Addresses, Candidate, "Primary") = 0
                          and then Addresses.Has_Member (Candidate, "Active")
                        then
                           Try_Secondary (Candidate);
                        end if;
                     end;
                  end loop;
               end if;
               if not Have_Recipient
                 or else not Signed_By_Address (To_String (Secret), Armor (Drive, Share, "PassphraseSignature"), Email)
                 or else not PGP.Unlock (Armor (Drive, Share, "Key"), To_String (Secret), Share_Key)
               then
                  return False;
               end if;
               Open_Node (Roots, Link, Share_Key, Root_Key);
               return True;
            exception
               when Unsupported =>
                  PGP.Clear (Root_Key);
                  PGP.Clear (Share_Key);
                  PGP.Clear (Address_Key);
                  return False;
            end Try_User;

            procedure Select_Address is
            begin
               if Try_User (Primary) then
                  return;
               end if;
               --  Bound password derivations and never sign with an older key.
               if Allow_Older and then Users.Length (Key_List) <= 8 then
                  for I in 1 .. Users.Length (Key_List) loop
                     declare
                        Candidate : constant J.Node := Users.Element (Key_List, I);
                     begin
                        if Number (Users, Candidate, "Primary") = 0
                          and then Users.Has_Member (Candidate, "Active")
                          and then Number (Users, Candidate, "Active") = 1
                          and then Try_User (Candidate)
                        then
                           return;
                        end if;
                     end;
                  end loop;
               end if;
               raise Unsupported;
            end Select_Address;
         begin
            Local_Email := To_Unbounded_String (Field (Addresses, Address, "Email"));
            if Length (Local_Email) = 0 or else (Writing and then Local_Email = Signer_Email)
              or else (Signer_Email /= "" and then not PGP.Import_Signer (Signer_Armor, Signer_Email, Verifiers (1)))
              or else Field (Users, User, "ID") /= Item.User_Id
              or else Field (Drive, Share, (if Explicit_Share then "Creator" else "CreatorEmail")) /= Email
              or else Field (Roots, Link, "SignatureEmail") /= Email
            then
               raise Unsupported;
            end if;
            for I in 1 .. Contributors.Last_Index loop
               declare
                  Pin : Contributor renames Contributors (I);
               begin
                  if Pin.Email = Local_Email or else Pin.Email = Email
                    or else (for some J in 1 .. I - 1 => Contributors (J).Email = Pin.Email)
                    or else not PGP.Import_Signer
                      (To_String (Pin.Certificate), To_String (Pin.Email), Verifiers (Contributor_Offset + I))
                  then
                     raise Unsupported;
                  end if;
               end;
            end loop;
            Select_Address;
            declare
               Direct_File : constant Boolean := Explicit_Share and then Restoring and then Remote_Path = "";
               Message : constant String :=
                 (if Direct_File then "" else Armor (Roots, Member (Roots, Root_Details, "Folder"), "NodeHashKey"));
               Hash_Key : Unbounded_String;
            begin
               --  Older roots used the address key to sign the lookup key.
               if not Direct_File and then not PGP.Open_Signed (Root_Key, Root_Key, Message, Hash_Key)
                 and then not Open_Metadata (Root_Key, Message, Hash_Key, Email)
               then
                  raise Unsupported;
               end if;
               --  Fresh transfers share the recovery lock so a retry cannot
               --  create a checkpoint between this check and the first write.
               if not Source_Current then
                  Status := SDK_Invalid_Config;
               elsif Restoring and then not Lock_Transfer (Destination & ".proton-part.lock") then
                  Diagnostic := To_Unbounded_String ("Cannot lock the Proton restore cache");
                  Status := SDK_Invalid_Config;
               elsif Writing and then Preview = null and then not Lock_Transfer (Checkpoint & ".lock") then
                  Diagnostic := To_Unbounded_String ("Cannot lock the Proton upload checkpoint");
                  Status := SDK_Invalid_Config;
               elsif (Writing or else Restoring) and then Hostkit.Fs.Is_Link (Checkpoint) then
                  Diagnostic := To_Unbounded_String ("Refusing a symbolic link at the Proton checkpoint path");
                  Status := SDK_Invalid_Config;
               elsif (Writing or else Restoring) and then not Resume and then Ada.Directories.Exists (Checkpoint) then
                  Diagnostic := To_Unbounded_String ("Existing Proton checkpoint. Retry with --remote-resume");
                  Status := SDK_Invalid_Config;
               elsif not Syncing and then Insufficient_Space then
                  Status := SDK_Invalid_Config;
               elsif Direct_File then
                  declare
                     File : constant J.Node := Member (Roots, Root_Details, "File");
                     Active : constant J.Node := Member (Roots, File, "ActiveRevision");
                     Author : constant String := Field (Roots, Active, "SignatureEmail");
                  begin
                     Status := Fetch_File
                       (Roots, File, Root_Key, Address_Key, Verifiers (First_Key (Author) .. Last_Key (Author)),
                        To_String (Item.Root_Id), Author, Destination, Revision_ID, Item, Resume, Action,
                        Diagnostic, Completed);
                  end;
               elsif Visit /= null or else Remote_Path /= "" then
                  Recovering := Syncing and then Resume and then Ada.Directories.Exists (Checkpoint);
                  if Pinned_Upload and then not Recovering then
                     Diagnostic := To_Unbounded_String ("No Proton upload checkpoint for this archive");
                     Status := SDK_Invalid_Config;
                  else
                     Status := Walk (Email, To_String (Hash_Key), To_String (Item.Root_Id), Root_Key, Remote_Path, 1);
                     if Status = SDK_Ok and then Action in Move_File | Move_Folder then
                        Folders.Clear;
                        Status := Walk (Email, To_String (Hash_Key), To_String (Item.Root_Id),
                                        Root_Key, Destination, 1);
                     end if;
                  end if;
               end if;
            end;
         end;
         Clear;
         if Source_Changed or else
           (Status = SDK_Ok and then (Preview /= null or else Action in Verify_File | Inspect_Upload | Confirm_Upload)
            and then not Source_Current)
         then
            Diagnostic := To_Unbounded_String ("Local archive changed during the Proton transfer. Check the source");
            return SDK_Invalid_Config;
         end if;
         return Status;
      exception
         when Unsupported | Invalid_Response | Constraint_Error =>
            Clear;
            Diagnostic := To_Unbounded_String
              ("Cannot verify the Proton key chain. Check the mailbox password and supported OpenPGP profile");
            return SDK_Crypto_Unavailable;
         when others =>
            Clear;
            raise;
      end Unlock_Root;

      function Authenticated_Request
        (Operation : Endpoint; Item : in out Account; Doc : in out J.Document;
         Diagnostic : out Unbounded_String;
         On_Refresh : access procedure (Updated : in out Account) := null) return SDK_Status
      is
         Reply : Unbounded_String;
         Result : SDK_Status;
      begin
         if Length (Item.Session.UID) = 0 then
            Diagnostic := To_Unbounded_String ("Native Proton login required");
            return SDK_Provider_Missing;
         end if;
         Result := Authorized_Exchange (Operation, Item, "", Reply, Diagnostic, On_Refresh => On_Refresh);
         if Result /= SDK_Ok then
            return Result;
         end if;
         Parse (Reply, Doc);
         if Doc.Has_Member (Doc.Root, "Error") then
            raise Invalid_Response;
         end if;
         Diagnostic := Null_Unbounded_String;
         return SDK_Ok;
      exception
         when Invalid_Response | Constraint_Error =>
            Diagnostic := To_Unbounded_String ("Invalid Proton session response");
            return SDK_HTTP_Failed;
      end Authenticated_Request;

      function Lookup_Key
        (Item : in out Account; Email, Fingerprint : String;
         Candidates, Certificate, Diagnostic : out Unbounded_String;
         Destination : String := "";
         On_Refresh : access procedure (Updated : in out Account) := null;
         Persist : access function (Updated : in out Account) return Boolean := null) return SDK_Status
      is
         package Fingerprints is new Ada.Containers.Indefinite_Ordered_Sets (String);
         Seen : Fingerprints.Set;
         Expected : constant String := Ada.Characters.Handling.To_Lower (Fingerprint);
         Data, Selected, Listing : Unbounded_String;
         Doc : J.Document;
         Address, Keys : J.Node;
         Status : SDK_Status;
         Invalid_List : exception;
         Verified : Boolean := False;
         Signed_At : aliased Long_Long_Integer := -1;
         List_Digest : String (1 .. 64);

         function Check_Epoch return SDK_Status is
            package Env renames Ada.Environment_Variables;
            package KT renames Proton_Drive.Transparency;
            Epoch : constant String := Env.Value ("BACKUP_PROTON_KT_EPOCH", "");
            Root : constant String := Env.Value ("BACKUP_PROTON_KT_TREE_HASH", "");
            Identifier : constant String := KT.Canonical (Email);
            Envelope : constant J.Node := Member (Doc, Address, "SignedKeyList");
            Revision, Minimum : Positive;
            VRF : Unbounded_String;
         begin
            if not Env.Exists ("BACKUP_PROTON_KT_EPOCH") and then not Env.Exists ("BACKUP_PROTON_KT_TREE_HASH") then
               return SDK_Ok;
            elsif Epoch'Length not in 1 .. 9 or else Epoch (Epoch'First) = '0'
              or else (for some C of Epoch => C not in '0' .. '9') or else Root'Length /= 64
              or else (for some C of Root => C not in '0' .. '9' | 'A' .. 'F' | 'a' .. 'f')
            then
               Diagnostic := To_Unbounded_String ("Provide a positive Proton KT epoch and 64 hex tree hash digits");
               return SDK_Invalid_Config;
            end if;
            Revision := Number (Doc, Envelope, "Revision");
            Minimum := Number (Doc, Envelope, "MinEpochID");
            if Minimum > Positive'Value (Epoch) then
               raise Invalid_List;
            end if;
            for N in Revision .. Revision + 1 loop
               declare
                  Path : constant String := Epoch & "/proof?Identifier=" & Percent_Encode (Identifier)
                    & "&Revision=" & Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Both);
                  Body_Text : Unbounded_String;
                  Response : J.Document;
                  Proof : J.Node;
                  Result : constant SDK_Status :=
                    Authorized_Exchange (Epoch_Proof, Item, "", Body_Text, Diagnostic, Path, On_Refresh);
               begin
                  if Result /= SDK_Ok then
                     return Result;
                  end if;
                  Parse (Body_Text, Response);
                  Proof := Member (Response, Response.Root, "Proof");
                  VRF := To_Unbounded_String (KT.Verify_VRF (Identifier, Field (Response, Proof, "Verifier")));
                  if Length (VRF) = 0 or else Number (Response, Proof, "Type") /= Boolean'Pos (N = Revision)
                    or else not KT.Verify_Path
                      (Response, Member (Response, Proof, "Neighbors"), Root, To_String (VRF),
                       Armor (Doc, Envelope, "Data"), N, Minimum, N /= Revision)
                  then
                     raise Invalid_List;
                  end if;
               end;
            end loop;
            return SDK_Ok;
         exception
            when Invalid_Response | Constraint_Error | Invalid_List =>
               Diagnostic := To_Unbounded_String ("Proton transparency proof failed. Check epoch, root and libsodium");
               return SDK_Crypto_Unavailable;
         end Check_Epoch;

         function Check_History return SDK_Status is
            ID : constant String := SHA256_Hex (Ada.Characters.Handling.To_Lower (Email));
            Index : Natural := 0;
         begin
            for I in 1 .. Item.Key_Lists.Last_Index loop
               if Item.Key_Lists (I).Address = ID then
                  Index := I;
                  exit;
               end if;
            end loop;
            if Index /= 0 then
               declare
                  Prior : constant Key_List_State := Item.Key_Lists (Index);
               begin
                  if Signed_At < Prior.Signed_At
                    or else (Signed_At = Prior.Signed_At and then List_Digest /= Prior.Digest)
                  then
                     Diagnostic := To_Unbounded_String ("Older or conflicting signed Proton key list. Lookup stopped.");
                     return SDK_Crypto_Unavailable;
                  end if;
               end;
            end if;
            --  Discovery alone must never establish trust or advance the saved time.
            if Expected = "" then
               return SDK_Ok;
            elsif Index = 0 and then Item.Key_Lists.Last_Index >= Max_Key_Lists then
               Diagnostic := To_Unbounded_String ("Proton session key list history is full. Use a local certificate.");
               return SDK_Invalid_Config;
            end if;
            declare
               Pending : Account := Item;
               State : constant Key_List_State := (ID, List_Digest, Signed_At);
            begin
               if Index = 0 then
                  Pending.Key_Lists.Append (State);
               else
                  Pending.Key_Lists.Replace_Element (Index, State);
               end if;
               --  Recheck the session digest even on identical results. A different
               --  process may have recorded a newer list while this lookup ran.
               if Persist /= null and then not Persist (Pending) then
                  Diagnostic := To_Unbounded_String ("Cannot save Proton key history. Reload the session and retry.");
                  return SDK_Invalid_Config;
               end if;
               Item := Pending;
            end;
            return SDK_Ok;
         end Check_History;

         procedure Check_List is
            Envelope : constant J.Node := Member (Doc, Address, "SignedKeyList");
            Text : constant String := Armor (Doc, Envelope, "Data");
            Signature : constant String := Armor (Doc, Envelope, "Signature");
            Signed : J.Document;
            Error : Jsonlib.Errors.Error_Info;

            Signers : array (1 .. Doc.Length (Keys)) of PGP.Key;
            Eligible : array (Signers'Range) of Boolean := [others => False];
            Companions : PGP.Companion_Keys (Signers'Range);
            Count : Natural := 0;
            Has_Legacy : Boolean := False;
            Pin_V6 : constant Boolean := Expected'Length = 64;

            procedure Match (Row : J.Node; Info : PGP.Certificate_Info; Flags : Natural) is
               Primary : constant Natural := Number (Doc, Row, "Primary");
            begin
               for I in 1 .. Signed.Length (Signed.Root) loop
                  declare
                     Entry_Info : constant J.Node := Signed.Element (Signed.Root, I);
                  begin
                     if Field (Signed, Entry_Info, "Fingerprint") = Info.Fingerprint then
                        declare
                           Hashes : constant J.Node := Member (Signed, Entry_Info, "SHA256Fingerprints");
                           function Equal_Hash (Index : Positive; Value : Unbounded_String) return Boolean is
                              H : constant J.Node := Signed.Element (Hashes, Index);
                           begin
                              return Signed.Kind (H) = J.String_Value and then Signed.As_String (H) = Value;
                           end Equal_Hash;
                        begin
                           if Primary > 1 or else Number (Signed, Entry_Info, "Primary") /= Primary
                             or else Number (Signed, Entry_Info, "Flags") /= Flags
                             or else not J.Is_Present (Hashes) or else Signed.Kind (Hashes) /= J.Array_Value
                             or else Signed.Length (Hashes) /= (if Length (Info.Subkey_Hash) > 0 then 2 else 1)
                             or else not Equal_Hash (1, Info.Primary_Hash)
                             or else (Length (Info.Subkey_Hash) > 0 and then not Equal_Hash (2, Info.Subkey_Hash))
                           then
                              raise Invalid_List;
                           end if;
                           return;
                        end;
                     end if;
                  end;
               end loop;
               raise Invalid_List;
            end Match;
         begin
            if Text'Length not in 1 .. 65_536 or else Signature'Length not in 1 .. 65_536
              or else (Doc.Has_Member (Envelope, "Revision") and then Number (Doc, Envelope, "Revision") = 0)
            then
               raise Invalid_List;
            end if;
            Jsonlib.Parsers.Parse (Text, Signed, Error);
            if Jsonlib.Errors.Failed (Error) or else Signed.Kind (Signed.Root) /= J.Array_Value
              or else Signed.Length (Signed.Root) /= Doc.Length (Keys)
            then
               raise Invalid_List;
            end if;
            --  Equal lengths and unique certificate IDs give a one-to-one match, independent of order.
            for I in 1 .. Doc.Length (Keys) loop
               declare
                  Row : constant J.Node := Doc.Element (Keys, I);
                  Flags : constant Natural := Number (Doc, Row, "Flags");
                  Value : constant String := Armor (Doc, Row, "PublicKey");
                  Legacy : constant PGP.Certificate_Info := PGP.Inspect_Certificate (Value, Email, Signers (I));
                  Supported : constant Boolean := Length (Legacy.Fingerprint) > 0;
                  Info : constant PGP.Certificate_Info :=
                    (if Supported then Legacy else PGP.Inspect_Companion (Value, Email, Companions (Count + 1)));
                  ID : constant String := To_String (Info.Fingerprint);
               begin
                  if ID = "" or else Seen.Contains (ID) then
                     raise Invalid_List;
                  end if;
                  Seen.Insert (ID);
                  Match (Row, Info, Flags);
                  Has_Legacy := Has_Legacy or Supported;
                  if Flags mod 4 = 3 then
                     if Supported then
                        Eligible (I) := Expected = "" or else Pin_V6 or else ID = Expected;
                     elsif not Pin_V6 or else ID = Expected then
                        Count := Count + 1;
                     end if;
                     Append (Listing, ID & (if Length (Info.Subkey_Hash) > 0 then " signing+encryption"
                                           elsif not Supported then " verification-only"
                                           else " signing") & ASCII.LF);
                     if ID = Expected then
                        Selected := To_Unbounded_String (Value);
                     end if;
                  end if;
               end;
            end loop;
            --  A mixed list still requires a v4 signature. A v6 pin also
            --  requires the selected key to co-sign the exact same data.
            if Has_Legacy then
               Verified := (for some I in Signers'Range =>
                              Eligible (I) and then PGP.Verify_Key_List
                                (Signers (I), Text, Signature, Signed_At'Access, Companions (1 .. Count), Pin_V6));
            else
               Verified := PGP.Verify_V6_Key_List (Companions (1 .. Count), Text, Signature, Signed_At);
            end if;
            if Verified then
               List_Digest := SHA256_Hex (Text);
            end if;
         end Check_List;
      begin
         Candidates := Null_Unbounded_String;
         Certificate := Null_Unbounded_String;
         if Length (Item.Session.UID) = 0 or else not PGP.Valid_Email (Email)
           or else (for some C of Email => C = '/')
           or else (Destination /= "" and then Expected = "")
           or else (Expected /= "" and then (Expected'Length not in 40 | 64 or else
                    (for some C of Expected => C not in '0' .. '9' | 'a' .. 'f')))
         then
            Diagnostic := To_Unbounded_String ("Expected an email and, when pinning, a full v4 or v6 fingerprint");
            return SDK_Invalid_Config;
         end if;
         Status := Authorized_Exchange (Public_Keys, Item, "", Data, Diagnostic, Percent_Encode (Email), On_Refresh);
         if Status /= SDK_Ok then
            return Status;
         end if;
         Parse (Data, Doc);
         --  Never substitute a catch-all or unverified key for an exact address.
         Address := Member (Doc, Doc.Root, "Address");
         Keys := Member (Doc, Address, "Keys");
         if Doc.Has_Member (Doc.Root, "Error") or else not J.Is_Present (Keys)
           or else Doc.Kind (Keys) /= J.Array_Value or else Doc.Length (Keys) > 32
         then
            raise Invalid_Response;
         end if;
         if Doc.Length (Keys) > 0 then
            if not Doc.Has_Member (Address, "SignedKeyList") then
               raise Invalid_List;
            end if;
            Check_List;
         end if;
         if Length (Listing) = 0 or else (Expected /= "" and then Length (Selected) = 0) then
            Diagnostic := To_Unbounded_String
              (if Expected = "" then "No supported active certificate for this address"
               else "Pinned fingerprint unavailable. Verify the current key with the owner");
            return SDK_Not_Found;
         elsif not Verified then
            raise Invalid_List;
         end if;
         Status := Check_Epoch;
         if Status /= SDK_Ok then
            return Status;
         end if;
         Status := Check_History;
         if Status /= SDK_Ok then
            return Status;
         elsif Destination /= "" and then not Store_Exclusive (Destination, To_String (Selected)) then
            Diagnostic := To_Unbounded_String ("Cannot save public certificate. Choose a new writable path");
            return SDK_Invalid_Config;
         end if;
         Candidates := Listing;
         Certificate := Selected;
         Diagnostic := Null_Unbounded_String;
         return SDK_Ok;
      exception
         when Invalid_List =>
            Diagnostic := To_Unbounded_String ("Cannot verify the signed Proton key list. Check the owner's key.");
            return SDK_Crypto_Unavailable;
         when Invalid_Response | Constraint_Error | Unsupported =>
            Diagnostic := To_Unbounded_String ("Invalid or ambiguous Proton address key response");
            return SDK_HTTP_Failed;
      end Lookup_Key;

      function Check_Quota
        (Item : in out Account; Space : out Quota_Info; Diagnostic : out Unbounded_String;
         On_Refresh : access procedure (Updated : in out Account) := null) return SDK_Status
      is
         Doc : J.Document;
         Result : constant SDK_Status := Authenticated_Request (User_Keys, Item, Doc, Diagnostic, On_Refresh);
      begin
         Space := (others => <>);
         if Result /= SDK_Ok then
            return Result;
         end if;
         declare
            User : constant J.Node := Member (Doc, Doc.Root, "User");
         begin
            if Field (Doc, User, "ID") /= Item.User_Id or else not Read_Quota (Doc, User, Space) then
               raise Invalid_Response;
            end if;
         end;
         return SDK_Ok;
      exception
         when Invalid_Response | Constraint_Error =>
            Diagnostic := To_Unbounded_String ("Proton did not return valid storage limits for this account");
            return SDK_HTTP_Failed;
      end Check_Quota;

      function Revoke (Item : in out Account; Diagnostic : out Unbounded_String) return SDK_Status is
         Doc : J.Document;
         Result : constant SDK_Status := Authenticated_Request (Sign_Out, Item, Doc, Diagnostic);
      begin
         if Result = SDK_Ok then
            Item := (others => <>);
         end if;
         return Result;
      end Revoke;

      function Logout_File
        (Path, Passphrase : String; Diagnostic : out Unbounded_String) return SDK_Status
      is
         Item : Account;
         Original, Save_Error : Unbounded_String;
         Result : SDK_Status;
      begin
         if not Load (Path, Passphrase, Item, Diagnostic) then
            return SDK_Invalid_Config;
         end if;
         Original := Item.File_Digest;
         Result := Revoke (Item, Diagnostic);
         if Result /= SDK_Ok then
            if Item.Rotated and then not Save (Path, Passphrase, Item, Save_Error, Replacing => True) then
               Diagnostic := To_Unbounded_String ("Logout unconfirmed and refreshed session could not be saved");
            else
               Diagnostic := To_Unbounded_String ("Proton logout unconfirmed. Session file retained. ") & Diagnostic;
            end if;
            return Result;
         end if;
         if not Update_Session (Path, "", Original) then
            Diagnostic := To_Unbounded_String ("Proton session revoked. Could not safely remove the local file");
            return SDK_Invalid_Config;
         end if;
         return SDK_Ok;
      end Logout_File;

      function Bootstrap
        (Item : in out Account;
         Diagnostic : out Unbounded_String;
         Mailbox_Password : String := "";
         Visit : access procedure (Name : String; Folder : Boolean) := null;
         Remote_Path, Destination : String := "";
         Resume : Boolean := False;
         Action : Drive_Action := Read_Only; Recursive : Boolean := False;
         Revision_ID : String := ""; On_Revision : access procedure (Info : Revision_Info) := null;
         Preview : access Sync_Plan := null;
         Preview_Base : access Unbounded_String := null;
         Require_Missing : Boolean := False;
         Report : access Transfer_Report := null;
         On_Refresh : access procedure (Updated : in out Account) := null;
         Source : Archive_State := No_Archive;
         Observe : access procedure (Name, Version : String) := null;
         Share_ID : String := "";
         Signer_Email, Signer_Armor : String := "";
         Progress : access procedure (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural) := null;
         Contributors : Contributor_Lists.Vector := Contributor_Lists.Empty_Vector;
         Link_Settings : Link_Options := (others => <>);
         Tree : access Tree_Identity := null)
         return SDK_Status
      is
         Result : SDK_Status;
         Doc : J.Document;
         Current : Account;
         Completed : Transfer_Report;
         Expected : Archive_State := No_Archive;

         function Unlock (Roots : J.Document; Details : J.Node) return SDK_Status is
           (Unlock_Root (Current, Item, Doc, Mailbox_Password, Diagnostic, Visit, Remote_Path,
                         Destination, Resume or else Action in Resume_Pinned | Inspect_Restore
                           | Recover_Upload | Inspect_Upload | Confirm_Upload,
                         Action, Recursive, Revision_ID, On_Revision, Preview, Preview_Base,
                         Require_Missing, Completed, On_Refresh, Expected, Observe, Roots, Details, Share_ID /= "",
                         Signer_Email, Signer_Armor, Contributors, Progress, Tree));

         function Invitation return SDK_Status is
            Joining : constant Boolean := Action = Accept_Invite;
            External : constant Boolean := Action in External_Viewer | External_Editor;
            Public : constant Boolean := Action in Link_Viewer | Link_Editor;
            Role : constant Natural := (if Action in Invite_Editor | External_Editor | Link_Editor then 6 else 4);
            Users, Salts, Addresses, Details : J.Document;
            User_Key, Address_Key, Share_Key : PGP.Key;
            Data, Packet, Signature, Acceptance, Local_Email, Address_ID : Unbounded_String;
            Status : SDK_Status;
            Random : CryptoLib.Random.Random_Source;
            procedure Clear is
            begin
               PGP.Clear (Share_Key);
               PGP.Clear (Address_Key);
               PGP.Clear (User_Key);
            end Clear;

            procedure Unlock_Address is
               User : constant J.Node := Member (Users, Users.Root, "User");
               Primary : constant J.Node := Find (Users, Member (Users, User, "Keys"));
               Salt : constant J.Node := Find (Salts, Member (Salts, Salts.Root, "KeySalts"),
                                                Field (Users, Primary, "ID"));
               List : constant J.Node := Member (Addresses, Addresses.Root, "Addresses");
               Matched : Boolean := False;
            begin
               if Field (Users, User, "ID") /= Item.User_Id or else not J.Is_Present (List)
                 or else Addresses.Kind (List) /= J.Array_Value
                 or else not PGP.Unlock (Armor (Users, Primary, "PrivateKey"),
                                         SRP.Key_Password (Mailbox_Password, Field (Salts, Salt, "KeySalt")), User_Key)
               then
                  raise Unsupported;
               end if;
               for I in 1 .. Addresses.Length (List) loop
                  declare
                     Row : constant J.Node := Addresses.Element (List, I);
                     Email : constant String := Field (Addresses, Row, "Email");
                     ID : constant String := Field (Addresses, Row, "ID");
                  begin
                     if Email = Local_Email and then (Joining or else Address_ID = ID) then
                        if Matched or else not Safe_ID (ID) then
                           raise Invalid_Response;
                        end if;
                        Address_ID := To_Unbounded_String (ID);
                        declare
                           Primary_Address : constant J.Node := Find (Addresses, Member (Addresses, Row, "Keys"));
                        begin
                           if Addresses.Has_Member (Primary_Address, "Active")
                             and then Number (Addresses, Primary_Address, "Active") /= 1
                           then
                              raise Unsupported;
                           end if;
                           Open_Child (Addresses, Primary_Address, User_Key, User_Key, Address_Key,
                                       "PrivateKey", "Token", "Signature");
                        end;
                        Matched := True;
                     end if;
                  end;
               end loop;
               if not Matched then
                  raise Unsupported;
               end if;
            end Unlock_Address;

            function Publish_Link return SDK_Status is
               Editing : constant Boolean := Destination /= "";
               Base : constant String := Share_ID & "/urls";
               Prefix : constant String := "https://drive.proton.me/urls/";
               ID : Unbounded_String := To_Unbounded_String (Destination);
               Secret, Encrypted, Wrapped, Public_URL, Payload : Unbounded_String;
               Salt, Auth_Salt, Proof, Modulus_ID : Unbounded_String;
               Flags : Natural;

               function New_Salt (Size : Ada.Streams.Stream_Element_Offset) return Unbounded_String is
                  Bytes : PGP.Octets (1 .. Size);
               begin
                  if CryptoLib.Random.Fill (Random, Bytes) /= CryptoLib.Errors.Ok then
                     raise Unsupported;
                  end if;
                  return To_Unbounded_String (Http_Client.Auth.Base64_Encode (From_Bytes (Bytes)));
               end New_Salt;

               function Read_Link (Confirm : Boolean) return SDK_Status is
                  Result : constant SDK_Status :=
                    Authorized_Exchange (Public_Links, Item, "", Data, Diagnostic, Base, On_Refresh);
                  List, Row, Expires : J.Node;
               begin
                  if Result /= SDK_Ok then
                     return Result;
                  end if;
                  Parse (Data, Doc);
                  List := Member (Doc, Doc.Root, "ShareURLs");
                  if Doc.Has_Member (Doc.Root, "Error") or else not J.Is_Present (List)
                    or else Doc.Kind (List) /= J.Array_Value
                  then
                     raise Invalid_Response;
                  elsif not Editing and then not Confirm then
                     if Doc.Length (List) = 0 then
                        return SDK_Ok;
                     end if;
                     Diagnostic := To_Unbounded_String ("A public link already exists. Specify its ID to update it");
                     return SDK_Invalid_Config;
                  elsif Doc.Length (List) /= 1 then
                     raise Invalid_Response;
                  end if;
                  Row := Doc.Element (List, 1);
                  if Field (Doc, Row, "ShareID") /= Share_ID or else Field (Doc, Row, "ShareURLID") /= ID
                    or else Field (Doc, Row, "CreatorEmail") /= Local_Email
                    or else Number (Doc, Row, "Permissions") not in 4 | 6
                  then
                     raise Invalid_Response;
                  end if;
                  declare
                     URL : constant String := Field (Doc, Row, "PublicUrl");
                  begin
                     if Ada.Strings.Fixed.Index (URL, Prefix) /= 1
                       or else not Safe_ID (URL (Prefix'Length + 1 .. URL'Last))
                       or else (Confirm and then Length (Public_URL) > 0 and then Public_URL /= URL)
                     then
                        raise Invalid_Response;
                     end if;
                     Public_URL := To_Unbounded_String (URL);
                  end;
                  if not Confirm then
                     Flags := Number (Doc, Row, "Flags");
                     if Flags not in 2 | 3
                       or else not PGP.Open_Token (Address_Key, Armor (Doc, Row, "Password"), Secret)
                       or else Length (Secret) not in 12 .. 72 or else (Flags = 3) /= (Length (Secret) > 12)
                       or else not Safe_ID (Slice (Secret, 1, 12))
                     then
                        raise Unsupported;
                     end if;
                  else
                     Expires := Member (Doc, Row, "ExpirationTime");
                     if Number (Doc, Row, "Permissions") /= Role or else Number (Doc, Row, "Flags") /= Flags
                       or else Armor (Doc, Row, "Password") /= Encrypted
                       or else Field (Doc, Row, "SharePassphraseKeyPacket") /= Wrapped
                       or else Field (Doc, Row, "SharePasswordSalt") /= Salt
                       or else Field (Doc, Row, "UrlPasswordSalt") /= Auth_Salt
                       or else (if not J.Is_Present (Expires) or else Doc.Kind (Expires) = J.Null_Value
                                then Link_Settings.Expiration /= 0
                                else Doc.Kind (Expires) /= J.Integer_Value
                                  or else Doc.As_Integer (Expires) /= Link_Settings.Expiration)
                     then
                        raise Invalid_Response;
                     end if;
                  end if;
                  return SDK_Ok;
               end Read_Link;
            begin
               Status := Read_Link (False);
               if Status /= SDK_Ok then
                  return Status;
               end if;
               if not Editing then
                  Secret := To_Unbounded_String (PGP.Writer.Link_Password (Random));
               end if;
               if Link_Settings.Replace_Password then
                  Secret := Unbounded_Slice (Secret, 1, 12) & Link_Settings.Password;
               end if;
               Flags := (if Length (Secret) = 12 then 2 else 3);
               Status := Authorized_Exchange (Link_Modulus, Item, "", Data, Diagnostic, "", On_Refresh);
               if Status /= SDK_Ok then
                  return Status;
               end if;
               Parse (Data, Doc);
               Modulus_ID := To_Unbounded_String (Field (Doc, Doc.Root, "ModulusID"));
               Salt := New_Salt (16);
               Auth_Salt := New_Salt (10);
               Proof := To_Unbounded_String
                 (SRP.Verifier (To_String (Secret), To_String (Auth_Salt), Field (Doc, Doc.Root, "Modulus")));
               if Length (Proof) /= 344 or else not Safe_ID (To_String (Modulus_ID)) then
                  raise Unsupported;
               end if;
               Wrapped := To_Unbounded_String (PGP.Writer.Password_Packet
                 (Random, Address_Key, Armor (Details, Details.Root, "Passphrase"),
                  SRP.Key_Password (To_String (Secret), To_String (Salt))));
               if Length (Wrapped) = 0 then
                  raise Unsupported;
               end if;
               Encrypted := To_Unbounded_String
                 (PGP.Writer.Enclose_Link_Password (Random, Address_Key, To_String (Secret)));
               Payload := To_Unbounded_String
                 ("{" & (if Editing then "" else JSON_Pair ("CreatorEmail", To_String (Local_Email)) & ",")
                  & """Permissions"":" & Role'Image & ",""Flags"":" & Flags'Image & ",""MaxAccesses"":0,"
                  & """ExpirationTime"":"
                  & (if Link_Settings.Expiration = 0 then "null" else Link_Settings.Expiration'Image)
                  & "," & JSON_Pair ("SharePasswordSalt", To_String (Salt))
                  & "," & JSON_Pair ("SharePassphraseKeyPacket", To_String (Wrapped))
                  & "," & JSON_Pair ("Password", To_String (Encrypted))
                  & "," & JSON_Pair ("UrlPasswordSalt", To_String (Auth_Salt))
                  & "," & JSON_Pair ("SRPVerifier", To_String (Proof))
                  & "," & JSON_Pair ("SRPModulusID", To_String (Modulus_ID)) & "}");
               Status := Authorized_Exchange
                 ((if Editing then Update_Link else Create_Link), Item, To_String (Payload), Data, Diagnostic,
                  Base & (if Editing then "/" & Destination else ""), On_Refresh);
               if Status /= SDK_Ok then
                  return Status;
               end if;
               Parse (Data, Doc);
               if Doc.Has_Member (Doc.Root, "Error") then
                  raise Invalid_Response;
               end if;
               if not Editing then
                  ID := To_Unbounded_String (Field (Doc, Member (Doc, Doc.Root, "ShareURL"), "ShareURLID"));
                  if not Safe_ID (To_String (ID)) then
                     raise Invalid_Response;
                  end if;
               end if;
               Status := Read_Link (True);
               if Status = SDK_Ok then
                  Report.Link_ID := ID;
                  Report.Public_URL := Public_URL & "#" & Slice (Secret, 1, 12);
               end if;
               return Status;
            exception
               when Invalid_Response | Constraint_Error =>
                  Diagnostic := To_Unbounded_String ("Public link not confirmed. Check existing links before retrying");
                  return SDK_HTTP_Failed;
            end Publish_Link;
         begin
            Status := Authorized_Exchange
              ((if Joining then Invitation_Details else Share_Details), Item, "", Data, Diagnostic,
               (if Joining then "/" & Destination else Share_ID), On_Refresh);
            if Status /= SDK_Ok then
               return Status;
            end if;
            Parse (Data, Details);
            if Details.Has_Member (Details.Root, "Error") then
               raise Invalid_Response;
            end if;
            if Joining then
               declare
                  Row : constant J.Node := Member (Details, Details.Root, "Invitation");
               begin
                  if Field (Details, Row, "InviterEmail") /= Signer_Email
                    or else Field (Details, Row, "InvitationID") /= Destination
                    or else (Details.Has_Member (Row, "ShareID") and then Field (Details, Row, "ShareID") /= Share_ID)
                    or else Number (Details, Row, "Permissions") not in 4 | 6
                  then
                     raise Invalid_Response;
                  end if;
                  Local_Email := To_Unbounded_String (Field (Details, Row, "InviteeEmail"));
                  Packet := To_Unbounded_String (Field (Details, Row, "KeyPacket"));
                  Signature := To_Unbounded_String (Field (Details, Row, "KeyPacketSignature"));
               end;
            else
               if Field (Details, Details.Root, "ShareID") /= Share_ID
                 or else Number (Details, Details.Root, "LinkType") not in 1 | 2
               then
                  raise Invalid_Response;
               end if;
               Address_ID := To_Unbounded_String (Field (Details, Details.Root, "AddressID"));
               Local_Email := To_Unbounded_String (Field (Details, Details.Root, "Creator"));
            end if;
            if Local_Email = Signer_Email then
               return SDK_Invalid_Config;
            end if;
            Status := Authenticated_Request (User_Keys, Item, Users, Diagnostic, On_Refresh);
            if Status = SDK_Ok then
               Status := Authenticated_Request (Key_Salts, Item, Salts, Diagnostic, On_Refresh);
            end if;
            if Status = SDK_Ok then
               Status := Authenticated_Request (Address_Keys, Item, Addresses, Diagnostic, On_Refresh);
            end if;
            if Status /= SDK_Ok then
               return Status;
            end if;
            Unlock_Address;
            if Joining then
               if not PGP.Writer.Accept_Invitation
                 (Address_Key, Signer_Armor, Signer_Email, To_String (Packet), To_String (Signature), Acceptance)
               then
                  raise Unsupported;
               end if;
               Clear;
               Status := Authorized_Exchange
                 (Join_Share, Item, "{" & JSON_Pair ("SessionKeySignature", To_String (Acceptance)) & "}",
                  Data, Diagnostic, "/" & Destination & "/accept", On_Refresh);
            else
               Open_Child (Details, Details.Root, Address_Key, Address_Key, Share_Key,
                           "Key", "Passphrase", "PassphraseSignature");
               CryptoLib.Random.Initialize_Production (Random);
               if Public then
                  Status := Publish_Link;
                  Clear;
                  return Status;
               elsif External then
                  Signature := To_Unbounded_String (PGP.Writer.External_Signature
                    (Address_Key, Armor (Details, Details.Root, "Passphrase"), Signer_Email));
                  if Length (Signature) = 0 then
                     raise Unsupported;
                  end if;
                  Clear;
                  Status := Authorized_Exchange
                    (External_Invitation, Item,
                     "{""ExternalInvitation"":{" & JSON_Pair ("InviterAddressID", To_String (Address_ID))
                     & "," & JSON_Pair ("InviteeEmail", Signer_Email) & ",""Permissions"":" & Role'Image
                     & "," & JSON_Pair ("ExternalInvitationSignature", To_String (Signature))
                     & "},""EmailDetails"":{}}", Data, Diagnostic, Share_ID & "/external-invitations", On_Refresh);
                  if Status /= SDK_Ok then
                     return Status;
                  end if;
                  Parse (Data, Doc);
                  declare
                     Row : constant J.Node := Member (Doc, Doc.Root, "ExternalInvitation");
                  begin
                     if Doc.Has_Member (Doc.Root, "Error")
                       or else not Safe_ID (Field (Doc, Row, "ExternalInvitationID"))
                       or else Field (Doc, Row, "InviteeEmail") /= Signer_Email
                       or else Field (Doc, Row, "ExternalInvitationSignature") /= Signature
                       or else Number (Doc, Row, "Permissions") /= Role
                     then
                        raise Invalid_Response;
                     end if;
                  end;
                  return SDK_Ok;
               end if;
               if not PGP.Writer.Invite (Random, Address_Key, Armor (Details, Details.Root, "Passphrase"),
                                         Signer_Armor, Signer_Email, Packet, Signature)
               then
                  raise Unsupported;
               end if;
               Clear;
               Status := Authorized_Exchange
                 (Create_Invitation, Item,
                  "{""Invitation"":{" & JSON_Pair ("InviterEmail", To_String (Local_Email))
                  & "," & JSON_Pair ("InviteeEmail", Signer_Email) & ",""Permissions"":" & Role'Image
                  & "," & JSON_Pair ("KeyPacket", To_String (Packet))
                  & "," & JSON_Pair ("KeyPacketSignature", To_String (Signature))
                  & ",""ExternalInvitationID"":null},""EmailDetails"":{}}",
                  Data, Diagnostic, Share_ID & "/invitations", On_Refresh);
            end if;
            if Status /= SDK_Ok then
               return Status;
            end if;
            Parse (Data, Doc);
            if Doc.Has_Member (Doc.Root, "Error") then
               raise Invalid_Response;
            end if;
            if Joining then
               Status := Authorized_Exchange (Share_Details, Item, "", Data, Diagnostic, Share_ID, On_Refresh);
               if Status /= SDK_Ok then
                  return Status;
               end if;
               Parse (Data, Doc);
               if Doc.Has_Member (Doc.Root, "Error") or else Field (Doc, Doc.Root, "ShareID") /= Share_ID
                 or else Field (Doc, Doc.Root, "AddressID") /= Address_ID
               then
                  raise Invalid_Response;
               end if;
            else
               declare
                  Row : constant J.Node := Member (Doc, Doc.Root, "Invitation");
               begin
                  if not Safe_ID (Field (Doc, Row, "InvitationID"))
                    or else Field (Doc, Row, "InviteeEmail") /= Signer_Email
                    or else Number (Doc, Row, "Permissions") /= Role
                    or else Field (Doc, Row, "KeyPacket") /= Packet
                    or else Field (Doc, Row, "KeyPacketSignature") /= Signature
                  then
                     raise Invalid_Response;
                  end if;
               end;
            end if;
            return SDK_Ok;
         exception
            when Unsupported =>
               Clear;
               Diagnostic := To_Unbounded_String ("Unable to verify the invitation, address or pinned public key");
               return SDK_Crypto_Unavailable;
            when Invalid_Response | Constraint_Error =>
               Clear;
               Diagnostic := To_Unbounded_String ("Invitation not confirmed. Check share access before retrying");
               return SDK_HTTP_Failed;
            when others =>
               Clear;
               raise;
         end Invitation;

         function Inbox return SDK_Status is
            package IDs is new Ada.Containers.Indefinite_Ordered_Sets (String);
            Data : Unbounded_String;
            Status : SDK_Status;
            Found : Boolean;

            function Read_Pages return SDK_Status is
               Anchors, Seen : IDs.Set;
               Anchor : Unbounded_String;
               List : J.Node;
               Result : SDK_Status;
            begin
               Found := False;
               loop
                  Result := Authorized_Exchange
                    (Inbox_Page, Item, "", Data, Diagnostic,
                     "?ShareTargetTypes%5B%5D=1&ShareTargetTypes%5B%5D=2"
                     & (if Length (Anchor) = 0 then "" else "&AnchorID=" & To_String (Anchor)), On_Refresh);
                  if Result /= SDK_Ok then
                     return Result;
                  end if;
                  Parse (Data, Doc);
                  List := Member (Doc, Doc.Root, "Invitations");
                  if Doc.Has_Member (Doc.Root, "Error") or else not J.Is_Present (List)
                    or else Doc.Kind (List) /= J.Array_Value
                  then
                     raise Invalid_Response;
                  end if;
                  for Index in 1 .. Doc.Length (List) loop
                     declare
                        Row : constant J.Node := Doc.Element (List, Index);
                        ID : constant String := Field (Doc, Row, "InvitationID");
                        Share : constant String := Field (Doc, Row, "ShareID");
                        Kind : constant Natural := Number (Doc, Row, "ShareTargetType");
                     begin
                        if not Safe_ID (ID) or else not Safe_ID (Share) or else Seen.Contains (ID) then
                           raise Invalid_Response;
                        end if;
                        Seen.Insert (ID);
                        if Kind in 1 | 2 then
                           if Visit /= null then
                              Visit (Share & " " & ID & (if Kind = 1 then " folder" else " file"), False);
                           elsif ID = Destination then
                              if Share /= Share_ID then
                                 raise Invalid_Response;
                              end if;
                              Found := True;
                           end if;
                        end if;
                     end;
                  end loop;
                  exit when not Flag (Doc, "More");
                  Anchor := To_Unbounded_String (Field (Doc, Doc.Root, "AnchorID"));
                  if not Safe_ID (To_String (Anchor)) or else Anchors.Contains (To_String (Anchor))
                    or else Doc.Length (List) = 0
                  then
                     raise Invalid_Response;
                  end if;
                  Anchors.Insert (To_String (Anchor));
               end loop;
               return SDK_Ok;
            end Read_Pages;
         begin
            if Length (Item.Session.UID) = 0 or else Resume or else Recursive or else Remote_Path /= ""
              or else (if Action = List_Inbox then Visit = null or else Share_ID /= "" or else Destination /= ""
                       else Visit /= null or else not Safe_ID (Share_ID) or else not Safe_ID (Destination))
            then
               Diagnostic := To_Unbounded_String ("Invalid incoming invitation request");
               return SDK_Invalid_Config;
            end if;
            Status := Read_Pages;
            if Status /= SDK_Ok or else Action = List_Inbox then
               return Status;
            elsif not Found then
               Diagnostic := To_Unbounded_String ("No matching pending Proton invitation");
               return SDK_Not_Found;
            end if;
            if Action = Accept_Invite then
               return Invitation;
            end if;
            Status := Authorized_Exchange
              (Reject_Invitation, Item, "", Data, Diagnostic, "/" & Destination & "/reject", On_Refresh);
            if Status /= SDK_Ok then
               return Status;
            end if;
            Parse (Data, Doc);
            if Doc.Has_Member (Doc.Root, "Error") then
               raise Invalid_Response;
            end if;
            Status := Read_Pages;
            if Status = SDK_Ok and then Found then
               Diagnostic := To_Unbounded_String ("Invitation rejection could not be confirmed");
               return SDK_HTTP_Failed;
            end if;
            return Status;
         end Inbox;

         function Manage_Access return SDK_Status is
            Public : constant Boolean := Remote_Path = "links";
            Members : constant Boolean := Remote_Path = "members";
            External : constant Boolean := Remote_Path = "external-invitations";
            Collection : constant String :=
              (if Public then "ShareURLs" elsif Members then "Members"
               elsif External then "ExternalInvitations" else "Invitations");
            ID_Field : constant String :=
              (if Public then "ShareURLID" elsif Members then "MemberID"
               elsif External then "ExternalInvitationID" else "InvitationID");
            Base : constant String := Share_ID & "/" & (if Public then "urls" else Remote_Path);
            Data, Original : Unbounded_String;
            Status : SDK_Status;
            Desired : constant Natural := (if Action = Set_Viewer then 4 else 6);
            Permission : Natural := 0;
            Found : Boolean;

            function Read_List (Confirm : Boolean) return SDK_Status is
               Result : constant SDK_Status :=
                 Authorized_Exchange ((if Public then Public_Links else Access_List), Item, "", Data,
                                      Diagnostic, Base, On_Refresh);
               List : J.Node;
            begin
               Found := False;
               if Result /= SDK_Ok then
                  return Result;
               end if;
               Parse (Data, Doc);
               List := Member (Doc, Doc.Root, Collection);
               if Doc.Has_Member (Doc.Root, "Error") or else not J.Is_Present (List)
                 or else Doc.Kind (List) /= J.Array_Value
               then
                  raise Invalid_Response;
               end if;
               for Index in 1 .. Doc.Length (List) loop
                  declare
                     Row : constant J.Node := Doc.Element (List, Index);
                     ID : constant String := Field (Doc, Row, ID_Field);
                     Email : constant String :=
                       Field (Doc, Row, (if Public then "CreatorEmail" elsif Members then "Email" else "InviteeEmail"));
                     Role : constant Natural := Number (Doc, Row, "Permissions");
                  begin
                     if not Safe_ID (ID) or else (Public and then Field (Doc, Row, "ShareID") /= Share_ID) then
                        raise Invalid_Response;
                     elsif Visit /= null then
                        Visit (ID & (case Role is
                                       when 4 => " viewer ", when 6 => " editor ", when 22 => " admin ",
                                       when others => " other ") & Email, False);
                     elsif ID = Destination then
                        if Found or else (Confirm and then Original /= Email) then
                           raise Invalid_Response;
                        end if;
                        Found := True;
                        Original := To_Unbounded_String (Email);
                        Permission := Role;
                     end if;
                  end;
               end loop;
               return SDK_Ok;
            end Read_List;
         begin
            if not Safe_ID (Share_ID) or else Length (Item.Session.UID) = 0 or else Resume or else Recursive
              or else Remote_Path not in "members" | "invitations" | "external-invitations" | "links"
              or else (Public and then Action not in List_Access | Revoke_Access)
              or else (Members and then Action = Resend_Invite)
              or else (if Action = List_Access then Visit = null or else Destination /= ""
                       else Visit /= null or else not Safe_ID (Destination))
            then
               Diagnostic := To_Unbounded_String ("Invalid Proton share access request");
               return SDK_Invalid_Config;
            end if;
            Status := Read_List (False);
            if Status /= SDK_Ok or else Action = List_Access then
               return Status;
            elsif not Found or else Permission not in 4 | 6 then
               Diagnostic := To_Unbounded_String ("Expected an existing viewer or editor ID");
               return SDK_Invalid_Config;
            elsif Action in Set_Viewer | Set_Editor and then Permission = Desired then
               return SDK_Ok;
            end if;
            Status := Authorized_Exchange
              ((case Action is
                   when Revoke_Access => (if Public then Remove_Public_Link else Access_Remove),
                   when Resend_Invite => Access_Resend,
                   when others => Access_Edit),
               Item, (if Action = Set_Viewer then "{""Permissions"":4}"
                      elsif Action = Set_Editor then "{""Permissions"":6}" else ""),
               Data, Diagnostic, Base & "/" & Destination & (if Action = Resend_Invite then "/sendemail" else ""),
               On_Refresh);
            if Status /= SDK_Ok then
               return Status;
            end if;
            Parse (Data, Doc);
            if Doc.Has_Member (Doc.Root, "Error") then
               raise Invalid_Response;
            elsif Action = Resend_Invite then
               return SDK_Ok;
            end if;
            Status := Read_List (True);
            if Status = SDK_Ok
              and then (if Action = Revoke_Access then Found else not Found or else Permission /= Desired)
            then
               Diagnostic := To_Unbounded_String ("Proton share access change could not be confirmed");
               return SDK_HTTP_Failed;
            end if;
            return Status;
         end Manage_Access;

         function Access_Share return SDK_Status is
            Data : Unbounded_String;
            Roots : J.Document;
            Direct_File : constant Boolean := Action = Read_Only and then Visit = null and then Remote_Path = "";
            Status : SDK_Status;
         begin
            if Action not in Read_Only | Upload_With_Parents | Sync_File
              or else (Action = Sync_File and then (Visit /= null or else
                         (Preview = null and then not Require_Missing and then Revision_ID = "")))
              or else (Action = Upload_With_Parents and then (Visit /= null or else Revision_ID /= ""))
              or else not Safe_ID (Share_ID) or else Mailbox_Password = ""
              or else Length (Item.Session.UID) = 0 or else On_Revision /= null
              or else (Resume and then Visit /= null)
              or else (Visit = null and then (Destination = "" or else Recursive
                       or else (not Direct_File and then not Valid_Creation_Path (Remote_Path))))
              or else (Visit /= null and then (Destination /= "" or else Revision_ID /= ""))
            then
               Diagnostic := To_Unbounded_String ("Invalid share request");
               return SDK_Invalid_Config;
            end if;
            Status := Authorized_Exchange (Share_Details, Item, "", Data, Diagnostic, Share_ID, On_Refresh);
            if Status /= SDK_Ok then
               return Status;
            end if;
            Parse (Data, Doc);
            Current := Item;
            Current.Volume_Id := To_Unbounded_String (Field (Doc, Doc.Root, "VolumeID"));
            Current.Root_Id := To_Unbounded_String (Field (Doc, Doc.Root, "LinkID"));
            Current.Share_Id := To_Unbounded_String (Share_ID);
            Current.Session.Address_Id := To_Unbounded_String (Field (Doc, Doc.Root, "AddressID"));
            if Field (Doc, Doc.Root, "ShareID") /= Share_ID
              or else Number (Doc, Doc.Root, "LinkType") /= (if Direct_File then 2 else 1)
              or else not Safe_ID (To_String (Current.Volume_Id)) or else not Safe_ID (To_String (Current.Root_Id))
              or else not Safe_ID (To_String (Current.Session.Address_Id))
            then
               raise Invalid_Response;
            end if;
            Status := Authorized_Exchange
              (Links, Item, "{""LinkIDs"":[""" & To_String (Current.Root_Id) & """]}", Data, Diagnostic,
               To_String (Current.Volume_Id) & "/links", On_Refresh);
            if Status /= SDK_Ok then
               return Status;
            end if;
            Parse (Data, Roots);
            declare
               List : constant J.Node := Member (Roots, Roots.Root, "Links");
            begin
               if not J.Is_Present (List) or else Roots.Kind (List) /= J.Array_Value or else Roots.Length (List) /= 1
                 or else Field (Roots, Member (Roots, Roots.Element (List, 1), "Link"), "LinkID") /= Current.Root_Id
                 or else (Direct_File and then
                            Number (Roots, Member (Roots, Roots.Element (List, 1), "Link"), "Type") /= 2)
               then
                  raise Invalid_Response;
               end if;
               return Unlock (Roots, Roots.Element (List, 1));
            end;
         end Access_Share;
      begin
         if Report /= null then
            Report.all := (others => <>);
         end if;
         declare
            Limit : Natural;
            pragma Unreferenced (Limit);
         begin
            Limit := Rate_Limit;
         exception
            when Constraint_Error =>
               Diagnostic := To_Unbounded_String ("Invalid BACKUP_PROTON_KIB_PER_SECOND");
               return SDK_Invalid_Config;
         end;
         if Preview_Base /= null then
            Preview_Base.all := Null_Unbounded_String;
            if Preview = null then
               Diagnostic := To_Unbounded_String ("Preview base requires a sync preview");
               return SDK_Invalid_Config;
            end if;
         end if;
         if (Action in Move_File | Move_Folder and then
               (Resume or else not Valid_Creation_Path (Remote_Path) or else not Valid_Creation_Path (Destination)
                or else Remote_Path = Destination
                or else (Action = Move_Folder and then Ada.Strings.Fixed.Index (Destination, Remote_Path & "/")
                         = Destination'First)))
           or else (Action in Restore_Trash | Delete_Trash
                    and then (Resume or else Destination /= "" or else not Safe_ID (Remote_Path)))
         then
            Diagnostic := To_Unbounded_String ("Invalid Proton move path or Trash link ID");
            return SDK_Invalid_Config;
         elsif Action in Resume_Pinned | Inspect_Restore | Recover_Upload | Inspect_Upload | Confirm_Upload
           and then (Revision_ID /= "" or else Destination = "")
         then
            Diagnostic := To_Unbounded_String ("Pinned transfer requires a local path and no revision override");
            return SDK_Invalid_Config;
         elsif Require_Missing and then (Action not in Sync_File | Sync_With_Parents or else Revision_ID /= "") then
            Diagnostic := To_Unbounded_String ("--if-missing requires sync without a revision ID");
            return SDK_Invalid_Config;
         elsif Preview /= null and then (Action not in Sync_File | Sync_With_Parents or else Resume) then
            Diagnostic := To_Unbounded_String ("Preview requires native sync without --remote-resume");
            return SDK_Invalid_Config;
         elsif (On_Revision /= null and then (Action /= Read_Only or else Remote_Path = "" or else Destination /= ""
                                           or else Visit /= null or else Resume or else Recursive))
           or else (Revision_ID /= "" and then (not Safe_ID (Revision_ID) or else On_Revision /= null
                                              or else Visit /= null or else Remote_Path = ""
                                              or else Action not in Read_Only | Verify_File | Sync_File
                                                | New_Revision | Trash_File | Trash_Empty_Folder
                                                | Inspect_Trash | Move_File | Move_Folder))
         then
            Diagnostic := To_Unbounded_String ("Invalid native Proton revision request");
            return SDK_Invalid_Config;
         elsif Action in Make_Path | Upload_With_Parents | Sync_File | Sync_With_Parents
           | Recover_Upload | Inspect_Upload | Confirm_Upload
           and then not Valid_Creation_Path (Remote_Path)
         then
            Diagnostic := To_Unbounded_String ("Invalid Proton path. Use 1 to 64 names relative to My Files");
            return SDK_Invalid_Config;
         elsif Action in Upload_With_Parents | Sync_File | Sync_With_Parents
           | Recover_Upload | Inspect_Upload | Confirm_Upload
           and then not Readable_Archive (Destination, Action in Sync_File | Sync_With_Parents | Confirm_Upload)
         then
            Diagnostic := To_Unbounded_String ("Expected a readable nonempty archive of at most 2 TiB");
            return SDK_Invalid_Config;
         end if;
         if Action in Verify_File | Upload | Upload_With_Parents | New_Revision | Sync_File | Sync_With_Parents
           | Recover_Upload | Inspect_Upload | Confirm_Upload
         then
            Expected := Inspect_Archive (Destination);
            if Expected = No_Archive or else (Source /= No_Archive and then Expected /= Source) then
               Diagnostic := To_Unbounded_String ("Local Proton archive missing, changed or inaccessible");
               return SDK_Invalid_Config;
            end if;
         end if;
         if Action = Share_Node and then (not Valid_Creation_Path (Remote_Path) or else Destination /= ""
           or else Share_ID /= "" or else Resume or else Recursive or else Visit /= null or else Mailbox_Password = "")
         then
            Diagnostic := To_Unbounded_String ("Expected an existing My Files path");
            return SDK_Invalid_Config;
         end if;
         if not Contributors.Is_Empty
           and then (Share_ID = "" or else Action not in Read_Only | Upload_With_Parents | Sync_File
                     or else Contributors.Last_Index > Max_Contributors
                     or else (for some Pin of Contributors =>
                       Length (Pin.Certificate) not in 1 .. 65_536 or else Length (Pin.Email) not in 3 .. 254
                       or else Index (Pin.Email, "@") = 0
                       or else (for some C of To_String (Pin.Email) => C <= ' ' or else C = ASCII.DEL)))
         then
            Diagnostic := To_Unbounded_String ("Invalid contributor list for Proton share");
            return SDK_Invalid_Config;
         end if;
         if Action in Link_Viewer | Link_Editor | External_Viewer | External_Editor then
            if not Safe_ID (Share_ID) or else Mailbox_Password = "" or else Length (Item.Session.UID) = 0
              or else Visit /= null or else Resume or else Recursive or else Remote_Path /= ""
              or else Signer_Armor /= ""
              or else (if Action in Link_Viewer | Link_Editor then
                         Report = null or else Signer_Email /= ""
                           or else (Destination /= "" and then not Safe_ID (Destination))
                           or else Link_Settings.Expiration < 0 or else Length (Link_Settings.Password) > 60
                           or else (not Link_Settings.Replace_Password and then Length (Link_Settings.Password) /= 0)
                           or else (for some C of To_String (Link_Settings.Password) => C < ' ' or else C = ASCII.DEL)
                       else Destination /= "" or else Signer_Email'Length not in 3 .. 254
                         or else Ada.Strings.Fixed.Index (Signer_Email, "@") not in 2 .. Signer_Email'Length - 1
                         or else (for some C of Signer_Email => C <= ' ' or else C in ASCII.DEL | '|' | ',' | ';'))
            then
               Diagnostic := To_Unbounded_String ("Invalid public link or external invitation settings");
               return SDK_Invalid_Config;
            end if;
            return Invitation;
         end if;
         if Action in Invite_Viewer | Invite_Editor | Accept_Invite then
            if not Safe_ID (Share_ID) or else Length (Item.Session.UID) = 0 or else Mailbox_Password = ""
              or else Visit /= null or else Resume or else Recursive or else Remote_Path /= ""
              or else Signer_Armor'Length not in 1 .. 65_536 or else Signer_Email'Length not in 3 .. 254
              or else (for some C of Signer_Email => C <= ' ' or else C = ASCII.DEL)
              or else Ada.Strings.Fixed.Index (Signer_Email, "@") = 0
              or else (if Action = Accept_Invite then not Safe_ID (Destination) else Destination /= "")
            then
               Diagnostic := To_Unbounded_String ("Expected a share, address and trusted public key");
               return SDK_Invalid_Config;
            end if;
            return (if Action = Accept_Invite then Inbox else Invitation);
         end if;
         if (Signer_Email /= "" or else Signer_Armor /= "")
           and then (Action not in Read_Only | Upload_With_Parents | Sync_File
                     or else Share_ID = "" or else Signer_Email = ""
                     or else Signer_Armor'Length not in 1 .. 65_536)
         then
            Diagnostic := To_Unbounded_String ("A pinned signer requires a share and public key");
            return SDK_Invalid_Config;
         end if;
         if Action in List_Inbox | Decline_Invite then
            return Inbox;
         elsif Action in List_Access .. Resend_Invite then
            return Manage_Access;
         elsif Share_ID /= "" then
            Result := Access_Share;
            if Result = SDK_Ok and then Report /= null then
               Report.all := Completed;
            end if;
            return Result;
         elsif Action = List_Shares then
            if Visit = null or else Remote_Path /= "" or else Destination /= "" or else Resume or else Recursive then
               return SDK_Invalid_Config;
            end if;
            Result := Authenticated_Request (Shares, Item, Doc, Diagnostic, On_Refresh);
            if Result /= SDK_Ok then
               return Result;
            end if;
            declare
               List : constant J.Node := Member (Doc, Doc.Root, "Shares");
            begin
               if not J.Is_Present (List) or else Doc.Kind (List) /= J.Array_Value then
                  raise Invalid_Response;
               end if;
               for I in 1 .. Doc.Length (List) loop
                  declare
                     N : constant J.Node := Doc.Element (List, I);
                     ID : constant String := Field (Doc, N, "ShareID");
                     Volume : constant String := Field (Doc, N, "VolumeID");
                  begin
                     if not Safe_ID (ID) or else not Safe_ID (Volume) then
                        raise Invalid_Response;
                     end if;
                     Visit (ID & " " & Volume, False);
                  end;
               end loop;
            end;
            return SDK_Ok;
         end if;
         Result := Authenticated_Request (My_Files, Item, Doc, Diagnostic, On_Refresh);
         if Result /= SDK_Ok then
            return Result;
         end if;
         Current := Item;
         Current.Volume_Id := To_Unbounded_String (Field (Doc, Member (Doc, Doc.Root, "Volume"), "VolumeID"));
         Current.Share_Id := To_Unbounded_String (Field (Doc, Member (Doc, Doc.Root, "Share"), "ShareID"));
         Current.Session.Address_Id := To_Unbounded_String (Field (Doc, Member (Doc, Doc.Root, "Share"), "AddressID"));
         Current.Root_Id := To_Unbounded_String
           (Field (Doc, Member (Doc, Member (Doc, Doc.Root, "Link"), "Link"), "LinkID"));
         if Tree /= null then
            declare
               Owner : constant String := SHA256_Hex
                 (To_String (Item.User_Id & ASCII.NUL & Current.Volume_Id & ASCII.NUL & Current.Root_Id));
            begin
               if Length (Item.User_Id) = 0 or else not Safe_ID (To_String (Current.Volume_Id))
                 or else not Safe_ID (To_String (Current.Root_Id))
                 or else (Length (Tree.Owner) > 0 and then Tree.Owner /= Owner)
               then
                  Diagnostic := To_Unbounded_String ("Proton sync account or volume changed");
                  return SDK_Invalid_Config;
               end if;
               Tree.Owner := To_Unbounded_String (Owner);
            end;
         end if;
         if (Visit /= null and then (Destination /= "" or else Resume))
           or else (Visit = null and then Recursive)
           or else (Action = Verify_File and then Resume)
           or else (Action = Restore_Parts and then (Destination = "" or else Resume or else Revision_ID /= ""))
           or else (Visit = null and then On_Revision = null
                    and then Action in Read_Only | Verify_File | Upload | Upload_With_Parents | New_Revision
                      | Sync_File | Sync_With_Parents
                    and then (Remote_Path = "") /= (Destination = ""))
           or else (Action in Make_Folder | Make_Path | Trash_File | Trash_Empty_Folder | Inspect_Trash
                    and then (Destination /= "" or else Resume))
           or else (Action not in Read_Only | List_Trash | List_Trash_Names
                    and then (Remote_Path = "" or else Visit /= null))
           or else (Action in List_Trash | List_Trash_Names
                    and then (Remote_Path /= "" or else Visit = null or else Recursive))
           or else ((Visit /= null or else Remote_Path /= "") and then Mailbox_Password = "")
         then
            raise Invalid_Response;
         end if;
         if Action = Watch_Events then
            declare
               Volume : constant String := To_String (Current.Volume_Id);
               package IDs is new Ada.Containers.Indefinite_Ordered_Sets (String);
               Seen : IDs.Set;
               Data : Unbounded_String;
               After : Unbounded_String := To_Unbounded_String (Destination);
            begin
               if Report = null or else Resume or else not Safe_ID (Volume)
                 or else (Destination /= "" and then not Safe_ID (Destination))
               then
                  return SDK_Invalid_Config;
               end if;
               Report.Volume_ID := Current.Volume_Id;
               loop
                  Seen.Insert (To_String (After));
                  Result := Authorized_Exchange
                    ((if Destination = "" then Latest_Event else Volume_Events), Item, "", Data, Diagnostic,
                     Volume & "/events/" & (if Destination = "" then "latest" else To_String (After)), On_Refresh);
                  if Result /= SDK_Ok then
                     return Result;
                  end if;
                  Parse (Data, Doc);
                  Report.Event_ID := To_Unbounded_String (Field (Doc, Doc.Root, "EventID"));
                  if not Safe_ID (To_String (Report.Event_ID)) or else Doc.Has_Member (Doc.Root, "Error") then
                     raise Invalid_Response;
                  end if;
                  exit when Destination = "";
                  declare
                     List : constant J.Node := Member (Doc, Doc.Root, "Events");
                     More : constant Boolean := Flag (Doc, "More");
                     Refresh : constant Boolean := Flag (Doc, "Refresh");
                  begin
                     if not J.Is_Present (List) or else Doc.Kind (List) /= J.Array_Value then
                        raise Invalid_Response;
                     end if;
                     Report.Changed := Report.Changed or else Refresh or else More or else Doc.Length (List) > 0
                       or else Report.Event_ID /= After;
                     --  Do not use partial pages or loop on a stale cursor.
                     if Refresh or else Seen.Contains (To_String (Report.Event_ID))
                       or else Natural (Seen.Length) > 64 or else Doc.Length (List) = 0
                       or else Natural (Report.Changes.Length) + Doc.Length (List) > 16_384
                     then
                        Report.Changes.Clear;
                        exit;
                     end if;
                     for Index in 1 .. Doc.Length (List) loop
                        declare
                           Event : constant J.Node := Doc.Element (List, Index);
                           Kind : constant Natural := Number (Doc, Event, "EventType");
                           Link : constant J.Node := Member (Doc, Event, "Link");
                           ID : constant String := Field (Doc, Link, "LinkID");
                           Parent : constant String := Field (Doc, Link, "ParentLinkID");
                        begin
                           if Kind > 3 or else not Safe_ID (ID) or else not Safe_ID (Parent) then
                              Report.Changes.Clear;
                              return SDK_Ok;
                           end if;
                           Report.Changes.Append
                             (Drive_Event'(To_Unbounded_String (Parent), To_Unbounded_String (ID), Kind = 1));
                        end;
                     end loop;
                     exit when not More;
                     After := Report.Event_ID;
                  end;
               end loop;
               return SDK_Ok;
            end;
         elsif Mailbox_Password /= "" then
            Result := Unlock (Doc, Member (Doc, Doc.Root, "Link"));
            if Result /= SDK_Ok then
               return Result;
            end if;
         end if;
         Item.Volume_Id := Current.Volume_Id;
         Item.Share_Id := Current.Share_Id;
         Item.Root_Id := Current.Root_Id;
         Item.Session.Address_Id := Current.Session.Address_Id;
         if Report /= null and then Preview = null then
            Report.all := Completed;
         end if;
         return SDK_Ok;
      exception
         when Invalid_Response | Constraint_Error =>
            Diagnostic := To_Unbounded_String ("Invalid Proton session or My Files response");
            return SDK_HTTP_Failed;
      end Bootstrap;
      function Stored_Transfer
        (Session_Path, Remote_Path, Local : String; Action : Drive_Action;
         Diagnostic : out Unbounded_String;
         Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
         Report : access Transfer_Report := null; Source : Archive_State := No_Archive;
         Observe : access procedure (Name, Version : String) := null;
         Progress : access procedure (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural) := null;
         Tree : access Tree_Identity := null)
         return SDK_Status
      is
         Item : Account;
         Saved : Boolean := False;
         procedure Ignore (Name : String; Folder : Boolean) is null;
         Save_Error : Unbounded_String;
         Result : SDK_Status;
      begin
         if Report /= null then
            Report.all := (others => <>);
         end if;
         if Action = List_Children and then (Observe = null or else Local /= "" or else Resume) then
            Diagnostic := To_Unbounded_String ("A shallow listing requires an observer and no local destination");
            return SDK_Invalid_Config;
         end if;
         if not Valid_Creation_Path (Remote_Path) then
            Diagnostic := To_Unbounded_String ("Invalid native Proton My Files path");
            return SDK_Invalid_Config;
         end if;
         declare
            Key : String := Credential (Session_Key);
            procedure Persist (Updated : in out Account) is
            begin
               Saved := Save (Session_Path, Key, Updated, Save_Error, Replacing => True);
            end Persist;
         begin
            if Load (Session_Path, Key, Item, Diagnostic) then
               declare
                  Password : String := Credential (Mailbox);
               begin
                  Result := Bootstrap
                    (Item, Diagnostic, Password, Remote_Path => Remote_Path, Destination => Local,
                     Resume => Resume, Action => (if Action = List_Children then Read_Only else Action),
                     Revision_ID => Revision_ID,
                     Require_Missing => Require_Missing, Report => Report, Source => Source,
                     On_Refresh => Persist'Access, Observe => Observe, Progress => Progress, Tree => Tree,
                     Recursive => Observe /= null and then Action /= List_Children,
                     Visit => (if Observe = null then null else Ignore'Access));
                  CryptoLib.Secure_Wipe.Wipe (Password'Address, Password'Length);
               exception
                  when others =>
                     CryptoLib.Secure_Wipe.Wipe (Password'Address, Password'Length);
                     raise;
               end;
               if Refreshed (Item) and then not Saved then
                  Persist (Item);
                  if not Saved then
                     Append (Diagnostic, " Could not save refreshed Proton session. Sign in again.");
                  end if;
               end if;
            else
               Result := SDK_Provider_Missing;
            end if;
            CryptoLib.Secure_Wipe.Wipe (Key'Address, Key'Length);
            return Result;
         exception
            when others =>
               CryptoLib.Secure_Wipe.Wipe (Key'Address, Key'Length);
               raise;
         end;
      exception
         when Credential_Error =>
            Diagnostic := To_Unbounded_String ("Cannot load Proton credentials from private files or the keyring");
            return SDK_Provider_Missing;
      end Stored_Transfer;
   end Protocol;

   package Live is new Protocol (Send, Concurrent_Storage => True);

   function Stored_Transfer
     (Session_Path, Remote_Path, Local : String; Action : Drive_Action;
      Diagnostic : out Unbounded_String;
      Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
      Report : access Transfer_Report := null; Source : Archive_State := No_Archive;
      Observe : access procedure (Name, Version : String) := null;
      Progress : access procedure (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural) := null;
      Tree : access Tree_Identity := null)
      return SDK_Status renames Live.Stored_Transfer;

   function Login
     (Username : String;
      Read_Secret : not null access function (Label : String) return String;
      Item : out Account;
      Diagnostic : out Unbounded_String;
      Prefer : Login_Methods := (others => <>);
      Used : access Login_Methods := null) return SDK_Status
   is
      Random : CryptoLib.Random.Random_Source;
   begin
      CryptoLib.Random.Initialize_Production (Random);
      return Live.Start (Username, Read_Secret, Random, Item, Diagnostic, Prefer, Used);
   end Login;

   function Lookup_Key
     (Item : in out Account; Email, Fingerprint : String;
      Candidates, Certificate, Diagnostic : out Unbounded_String;
      Destination : String := "";
      On_Refresh : access procedure (Updated : in out Account) := null;
      Persist : access function (Updated : in out Account) return Boolean := null)
      return SDK_Status renames Live.Lookup_Key;

   function Check_Quota
     (Item : in out Account; Space : out Quota_Info; Diagnostic : out Unbounded_String;
      On_Refresh : access procedure (Updated : in out Account) := null)
      return SDK_Status renames Live.Check_Quota;

   --  For Sync_File, Revision_ID requires the specified active revision.
   --  Require_Missing prevents sync from revising an existing file.
   --  Preview_Base receives its ID or an empty string for a missing file.
   --  Sync previews and errors clear Report.
   --  Passing Preview requests a read-only sync plan, valid only on SDK_Ok.
   function Check_Drive
     (Item : in out Account;
      Diagnostic : out Unbounded_String;
      Mailbox_Password : String := "";
      Visit : access procedure (Name : String; Folder : Boolean) := null;
      Remote_Path, Destination : String := "";
      Resume : Boolean := False;
      Action : Drive_Action := Read_Only; Recursive : Boolean := False;
      Revision_ID : String := ""; On_Revision : access procedure (Info : Revision_Info) := null;
      Preview : access Sync_Plan := null;
      Preview_Base : access Unbounded_String := null;
      Require_Missing : Boolean := False;
      Report : access Transfer_Report := null;
      On_Refresh : access procedure (Updated : in out Account) := null;
      Source : Archive_State := No_Archive;
      Observe : access procedure (Name, Version : String) := null;
      Share_ID : String := "";
      Signer_Email, Signer_Armor : String := "";
      Progress : access procedure (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural) := null;
      Contributors : Contributor_Lists.Vector := Contributor_Lists.Empty_Vector;
      Link_Settings : Link_Options := (others => <>);
      Tree : access Tree_Identity := null)
      return SDK_Status renames Live.Bootstrap;

   function Logout_File
     (Path, Passphrase : String; Diagnostic : out Unbounded_String) return SDK_Status renames Live.Logout_File;

   function Logout (Item : in out Account) return Boolean is
      Diagnostic : Unbounded_String;
   begin
      return Live.Revoke (Item, Diagnostic) = SDK_Ok;
   end Logout;

   package Cipher renames CryptoLib.ChaCha20_Poly1305;
   use Ada.Streams;
   subtype Bytes is Stream_Element_Array;
   subtype Key_Buffer is Bytes (1 .. Stream_Element_Offset (Cipher.AEAD_Key_Length));
   subtype Salt_Buffer is Bytes (1 .. 16);
   subtype Nonce_Buffer is Bytes (1 .. Stream_Element_Offset (Cipher.Nonce_Length));
   Magic : constant String := "backup-proton-account-v1" & ASCII.LF;

   function Derive (Passphrase : String; Salt : Salt_Buffer; Key : out Key_Buffer) return Boolean is
     (Passphrase'Length > 0 and then CryptoLib.Argon2.Derive
        (CryptoLib.Argon2.Argon2id, To_Bytes (Passphrase), Salt, 3, 65_536, 1, Key) = CryptoLib.Errors.Ok);

   function Queue_Listing (Tree, Data : String; Opening : Boolean) return String is
      Header : constant Natural := Salt_Buffer'Length + Nonce_Buffer'Length;
      Overhead : constant Natural := Header + Cipher.Tag_Length;
      Random : CryptoLib.Random.Random_Source;
      Salt : Salt_Buffer;
      Nonce : Nonce_Buffer;
      Key : Key_Buffer;
      Context : constant String := "backup-proton-queue-v1" & ASCII.NUL & Tree;

      function Transform return String is
         Password : String := Credential (Session_Key);
         Ready : Boolean;
      begin
         Ready := Derive (Password, Salt, Key);
         CryptoLib.Secure_Wipe.Wipe (Password'Address, Password'Length);
         if not Ready then
            return "";
         end if;
         declare
            Size : constant Natural := (if Opening then Data'Length - Overhead else Data'Length + Cipher.Tag_Length);
            type Buffer is access Bytes;
            procedure Free is new Ada.Unchecked_Deallocation (Bytes, Buffer);
            Output : Buffer := new Bytes (1 .. Stream_Element_Offset (Size));
            Result : Unbounded_String;
            procedure Clear is
            begin
               CryptoLib.Secure_Wipe.Wipe (Output.all'Address, Output'Length);
               Free (Output);
            end Clear;
         begin
            if Opening then
               if Cipher.Open_AEAD (Key, Nonce, To_Bytes (Context),
                                    To_Bytes (Data (Data'First + Header .. Data'Last)), Output.all)
                 = CryptoLib.Errors.Ok
               then
                  Result := To_Unbounded_String (From_Bytes (Output.all));
               end if;
            elsif Cipher.Seal_AEAD (Key, Nonce, To_Bytes (Context), To_Bytes (Data), Output.all)
              = CryptoLib.Errors.Ok
            then
               Result := To_Unbounded_String (From_Bytes (Salt & Nonce) & From_Bytes (Output.all));
            end if;
            Clear;
            return To_String (Result);
         exception
            when others =>
               if Output /= null then
                  Clear;
               end if;
               raise;
         end;
      exception
         when others =>
            CryptoLib.Secure_Wipe.Wipe (Password'Address, Password'Length);
            raise;
      end Transform;
   begin
      if not Configured (Session_Key) or else Data'Length not in 1 .. 2_097_152 + Overhead
        or else (if Opening then Data'Length <= Overhead else Data'Length > 2_097_152)
      then
         return "";
      end if;
      if Opening then
         Salt := To_Bytes (Data (Data'First .. Data'First + Salt'Length - 1));
         Nonce := To_Bytes (Data (Data'First + Salt'Length .. Data'First + Header - 1));
      else
         CryptoLib.Random.Initialize_Production (Random);
         if CryptoLib.Random.Fill (Random, Salt) /= CryptoLib.Errors.Ok
           or else CryptoLib.Random.Fill (Random, Nonce) /= CryptoLib.Errors.Ok
         then
            return "";
         end if;
      end if;
      return Result : constant String := Transform do
         CryptoLib.Secure_Wipe.Wipe (Key'Address, Key'Length);
      end return;
   exception
      when others =>
         CryptoLib.Secure_Wipe.Wipe (Key'Address, Key'Length);
         return "";
   end Queue_Listing;

   function Refreshed (Item : Account) return Boolean is (Item.Rotated);

   function History_JSON (Item : Account) return String is
      Result : Unbounded_String;
   begin
      if Item.Key_Lists.Is_Empty then
         return "";
      end if;
      Append (Result, ",""KeyLists"":[");
      for I in 1 .. Item.Key_Lists.Last_Index loop
         declare
            State : constant Key_List_State := Item.Key_Lists (I);
         begin
            if I > 1 then
               Append (Result, ',');
            end if;
            Append (Result, "{" & JSON_Pair ("Address", State.Address) & "," & JSON_Pair ("Digest", State.Digest)
                    & ",""SignedAt"":" & State.Signed_At'Image & "}");
         end;
      end loop;
      return To_String (Result) & "]";
   end History_JSON;

   procedure Load_History (Doc : J.Document; Item : in out Account) is
      List : constant J.Node := Member (Doc, Doc.Root, "KeyLists");
      function Valid_Hash (Value : String) return Boolean is
        (Value'Length = 64 and then (for all C of Value => C in '0' .. '9' | 'a' .. 'f'));
   begin
      if not Doc.Has_Member (Doc.Root, "KeyLists") then
         return;
      elsif not J.Is_Present (List) or else Doc.Kind (List) /= J.Array_Value
        or else Doc.Length (List) > Max_Key_Lists
      then
         raise Invalid_Response;
      end if;
      for I in 1 .. Doc.Length (List) loop
         declare
            Row : constant J.Node := Doc.Element (List, I);
            ID : constant String := Field (Doc, Row, "Address");
            Digest : constant String := Field (Doc, Row, "Digest");
            Stamp : constant J.Node := Member (Doc, Row, "SignedAt");
         begin
            if not Valid_Hash (ID) or else not Valid_Hash (Digest)
              or else not J.Is_Present (Stamp) or else Doc.Kind (Stamp) /= J.Integer_Value
              or else Doc.As_Integer (Stamp) not in 0 .. 2 ** 32 - 1
              or else (for some Prior of Item.Key_Lists => Prior.Address = ID)
            then
               raise Invalid_Response;
            end if;
            Item.Key_Lists.Append (Key_List_State'(ID, Digest, Doc.As_Integer (Stamp)));
         end;
      end loop;
   end Load_History;

   function Save
     (Path, Passphrase : String;
      Item : in out Account;
      Diagnostic : out Unbounded_String;
      Replacing : Boolean := False) return Boolean
   is
      use GNAT.OS_Lib;
      Temp : constant String := Temporary_Name (Path);
      Random : CryptoLib.Random.Random_Source;
      Salt : Salt_Buffer;
      Nonce : Nonce_Buffer;
      Key : Key_Buffer;
      Plain : Bytes := To_Bytes
        ("{" & JSON_Pair ("UID", To_String (Item.Session.UID)) & ","
         & JSON_Pair ("UserID", To_String (Item.User_Id)) & ","
         & JSON_Pair ("AccessToken", To_String (Item.Session.Access_Token)) & ","
         & JSON_Pair ("RefreshToken", To_String (Item.Session.Refresh_Token)) & History_JSON (Item) & "}");
      Wire : Bytes (1 .. Plain'Length + Stream_Element_Offset (Cipher.Tag_Length));
      FD : File_Descriptor := Invalid_FD;
      Created, OK : Boolean := False;
      New_Digest : Unbounded_String;
      procedure Clear is
      begin
         CryptoLib.Secure_Wipe.Wipe (Key'Address, Key'Length);
         CryptoLib.Secure_Wipe.Wipe (Plain'Address, Plain'Length);
      end Clear;
   begin
      Diagnostic := To_Unbounded_String ("Unable to protect native Proton session");
      CryptoLib.Random.Initialize_Production (Random);
      if Path = "" or else Length (Item.Session.UID) = 0 or else Hostkit.Fs.Is_Link (Path)
        or else Magic'Length + Salt'Length + Nonce'Length + Wire'Length > 65_536
        or else CryptoLib.Random.Fill (Random, Salt) /= CryptoLib.Errors.Ok
        or else CryptoLib.Random.Fill (Random, Nonce) /= CryptoLib.Errors.Ok
        or else not Derive (Passphrase, Salt, Key)
        or else Cipher.Seal_AEAD (Key, Nonce, To_Bytes (Magic), Plain, Wire) /= CryptoLib.Errors.Ok
      then
         Clear;
         return False;
      end if;
      Clear;
      FD := Create_New_File (Temp, Binary);
      if FD = Invalid_FD then
         return False;
      end if;
      Created := True;
      declare
         Data : constant Bytes := To_Bytes (Magic) & Salt & Nonce & Wire;
      begin
         New_Digest := To_Unbounded_String (SHA256_Hex (From_Bytes (Data)));
         if not Backup.Platform.Set_Permissions (Temp, 8#600#)
           or else Write (FD, Data'Address, Data'Length) /= Data'Length
         then
            raise Invalid_Response;
         end if;
      end;
      Close (FD, OK);
      FD := Invalid_FD;
      if not OK or else not
        (if Replacing then Update_Session (Path, Temp, Item.File_Digest)
         else Hostkit.Fs.Move_Exclusive (Temp, Path))
      then
         raise Invalid_Response;
      end if;
      Item.File_Digest := New_Digest;
      Diagnostic := Null_Unbounded_String;
      return True;
   exception
      when others =>
         Clear;
         if FD /= Invalid_FD then
            Close (FD);
         end if;
         if Created then
            Delete_File (Temp, OK);
         end if;
         return False;
   end Save;

   function Load
     (Path, Passphrase : String;
      Item : out Account;
      Diagnostic : out Unbounded_String) return Boolean
   is
      Key : Key_Buffer;
      Loaded : Account;
      use type Ada.Directories.File_Kind;
      Header : constant Stream_Element_Offset := Magic'Length + Salt_Buffer'Length + Nonce_Buffer'Length;
      Error : Jsonlib.Errors.Error_Info;
      Doc : J.Document;
   begin
      Item := (others => <>);
      Diagnostic := To_Unbounded_String ("Unable to open native Proton session");
      if Hostkit.Fs.Is_Link (Path) or else not Ada.Directories.Exists (Path)
        or else Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
        or else Ada.Directories.Size (Path) not in
          Ada.Directories.File_Size (Header) + Ada.Directories.File_Size (Cipher.Tag_Length) + 1 .. 65_536
      then
         return False;
      end if;
      declare
         Raw : constant String := Project_Tools.Files.Read_Raw_File (Path);
         Data : constant Bytes := To_Bytes (Raw);
         Plain : Bytes (1 .. Data'Length - Header - Stream_Element_Offset (Cipher.Tag_Length));
      begin
         Loaded.File_Digest := To_Unbounded_String (SHA256_Hex (Raw));
         if Data (1 .. Magic'Length) /= To_Bytes (Magic)
           or else not Derive (Passphrase, Data (Magic'Length + 1 .. Magic'Length + 16), Key)
           or else Cipher.Open_AEAD
             (Key, Data (Header - 11 .. Header), To_Bytes (Magic), Data (Header + 1 .. Data'Last), Plain)
             /= CryptoLib.Errors.Ok
         then
            raise Invalid_Response;
         end if;
         CryptoLib.Secure_Wipe.Wipe (Key'Address, Key'Length);
         Jsonlib.Parsers.Parse (From_Bytes (Plain), Doc, Error);
         CryptoLib.Secure_Wipe.Wipe (Plain'Address, Plain'Length);
         if Jsonlib.Errors.Failed (Error) then
            return False;
         end if;
      end;
      Loaded.Session.UID := To_Unbounded_String (Field (Doc, Doc.Root, "UID"));
      Loaded.User_Id := To_Unbounded_String (Field (Doc, Doc.Root, "UserID"));
      Tokens (Doc, Loaded.Session);
      Load_History (Doc, Loaded);
      Item := Loaded;
      Diagnostic := Null_Unbounded_String;
      return True;
   exception
      when others =>
         CryptoLib.Secure_Wipe.Wipe (Key'Address, Key'Length);
         return False;
   end Load;
end Proton_Drive.Accounts;
