with Ada.Text_IO;
with Interfaces.C;
with Jsonlib.Serializers;
with Proton_Drive.Runtime;
with System;
separate (Proton_Drive.Accounts)
function Hardware_Response
  (Doc : J.Document; Factor : J.Node; Read_Secret : not null access function (Label : String) return String;
   Authenticator : access procedure
     (RP, Client : String; Credential, Data, Signature : out Unbounded_String))
   return String
is
   package C renames Interfaces.C;
   use type C.int;
   use type C.size_t;
   use System;
   Options : constant J.Node := Member (Doc, Member (Doc, Factor, "FIDO2"), "AuthenticationOptions");
   PK : constant J.Node := Member (Doc, Options, "publicKey");
   Allowed : constant J.Node := Member (Doc, PK, "allowCredentials");
   RP : constant String := Field (Doc, PK, "rpId");

   function Binary (List : J.Node; Limit : Positive) return String is
   begin
      if Doc.Kind (List) /= J.Array_Value or else Doc.Length (List) not in 1 .. Limit then
         raise Invalid_Response;
      end if;
      return Bytes : String (1 .. Doc.Length (List)) do
         for I in Bytes'Range loop
            Bytes (I) := Character'Val (Doc.As_Integer (Doc.Element (List, I)));
         end loop;
      end return;
   end Binary;

   function Challenge return String is
      Bytes : constant String := Binary (Member (Doc, PK, "challenge"), 1024);
      Encoded : String := Http_Client.Auth.Base64_Encode (Bytes);
   begin
      if Bytes'Length < 16 then
         raise Invalid_Response;
      end if;
      for I in Encoded'Range loop
         case Encoded (I) is
            when '+' => Encoded (I) := '-';
            when '/' => Encoded (I) := '_';
            when '=' => return Encoded (1 .. I - 1);
            when others => null;
         end case;
      end loop;
      return Encoded;
   end Challenge;

   function ID (I : Positive) return String is
     (Binary (Member (Doc, Doc.Element (Allowed, I), "id"), 1024));

   function Client return String is
     ("{""type"":""webauthn.get"",""challenge"":""" & Challenge
     & """,""origin"":""https://account.proton.me"",""crossOrigin"":false}");
   Required : constant Boolean := Doc.Has_Member (PK, "userVerification")
     and then Field (Doc, PK, "userVerification") = "required";
   function Response (Key, Data, Signature : String) return String is
      IDs : Unbounded_String;
      function B64 (Value : String) return String renames Http_Client.Auth.Base64_Encode;
   begin
      if not (for some I in 1 .. Doc.Length (Allowed) => Key = ID (I))
        or else Signature'Length not in 1 .. 4096 or else Data'Length not in 37 .. 4096
        or else Data (Data'First .. Data'First + 31) /=
          From_Bytes (Ada.Streams.Stream_Element_Array (SHA256_Of (RP)))
        or else Character'Pos (Data (Data'First + 32)) mod 2 /= 1
        or else (Required and then Character'Pos (Data (Data'First + 32)) / 4 mod 2 /= 1)
      then
         raise Invalid_Response;
      end if;
      for B of Key loop
         if Length (IDs) > 0 then
            Append (IDs, ',');
         end if;
         Append (IDs, Natural'Image (Character'Pos (B)));
      end loop;
      return "{""FIDO2"":{""AuthenticationOptions"":" & Jsonlib.Serializers.To_String (Doc, Options)
        & "," & JSON_Pair ("ClientData", B64 (Client)) & "," & JSON_Pair ("AuthenticatorData", B64 (Data))
        & "," & JSON_Pair ("Signature", B64 (Signature)) & ",""CredentialID"":[" & To_String (IDs) & "]}}";
   end Response;

   function Request return String is
      function Sym (Name : String) return Address is (Runtime.Symbol (Runtime.Fido, "fido_" & Name));
      subtype Size is C.size_t;
      procedure Init (Flags : C.int) with Import, Convention => C, Address => Sym ("init");
      function New_List (N : Size) return Address with Import, Convention => C, Address => Sym ("dev_info_new");
      procedure Free_List (P : access Address; N : Size) with Import, Convention => C, Address => Sym ("dev_info_free");
      function Manifest (P : Address; N : Size; Found : access Size) return C.int
        with Import, Convention => C, Address => Sym ("dev_info_manifest");
      function Device (P : Address; I : Size) return Address
        with Import, Convention => C, Address => Sym ("dev_info_ptr");
      function Path (P : Address) return Address with Import, Convention => C, Address => Sym ("dev_info_path");
      function New_Device return Address with Import, Convention => C, Address => Sym ("dev_new");
      procedure Free_Device (P : access Address) with Import, Convention => C, Address => Sym ("dev_free");
      function Open (P, File : Address) return C.int with Import, Convention => C, Address => Sym ("dev_open");
      function Close (P : Address) return C.int with Import, Convention => C, Address => Sym ("dev_close");
      function Timeout (P : Address; MS : C.int) return C.int
        with Import, Convention => C, Address => Sym ("dev_set_timeout");
      function New_Assertion return Address with Import, Convention => C, Address => Sym ("assert_new");
      procedure Free_Assertion (P : access Address) with Import, Convention => C, Address => Sym ("assert_free");
      function Set_RP (P : Address; Domain : C.char_array) return C.int
        with Import, Convention => C, Address => Sym ("assert_set_rp");
      function Set_Client (P, Data : Address; N : Size) return C.int
        with Import, Convention => C, Address => Sym ("assert_set_clientdata");
      function Allow (P, Data : Address; N : Size) return C.int
        with Import, Convention => C, Address => Sym ("assert_allow_cred");
      function Set_UV (P : Address; Flag : C.int) return C.int
        with Import, Convention => C, Address => Sym ("assert_set_uv");
      function Get (D, A, PIN : Address) return C.int
        with Import, Convention => C, Address => Sym ("dev_get_assert");
      function Credential (P : Address; I : Size) return Address
        with Import, Convention => C, Address => Sym ("assert_id_ptr");
      function Credential_Length (P : Address; I : Size) return Size
        with Import, Convention => C, Address => Sym ("assert_id_len");
      function Auth (P : Address; I : Size) return Address
        with Import, Convention => C, Address => Sym ("assert_authdata_raw_ptr");
      function Auth_Length (P : Address; I : Size) return Size
        with Import, Convention => C, Address => Sym ("assert_authdata_raw_len");
      function Sig (P : Address; I : Size) return Address
        with Import, Convention => C, Address => Sym ("assert_sig_ptr");
      function Sig_Length (P : Address; I : Size) return Size
        with Import, Convention => C, Address => Sym ("assert_sig_len");

      List, D, A : aliased Address := Null_Address;
      Count : aliased Size := 0;
      Opened : Boolean := False;
      Result : Unbounded_String;

      procedure Release is
         Ignored : C.int;
         pragma Unreferenced (Ignored);
      begin
         if Opened then
            Ignored := Close (D);
            Opened := False;
         end if;
         if D /= Null_Address then
            Free_Device (D'Access);
         end if;
         if A /= Null_Address then
            Free_Assertion (A'Access);
         end if;
         if List /= Null_Address then
            Free_List (List'Access, 8);
         end if;
      end Release;

      function Copy (P : Address; N : Size) return String is
      begin
         if P = Null_Address or else N not in 1 .. 4096 then
            raise Invalid_Response;
         end if;
         declare
            Data : String (1 .. Natural (N)) with Import, Address => P;
         begin
            return Data;
         end;
      end Copy;

      Client_Data : constant String := Client;
   begin
      Init (0);
      List := New_List (8);
      if List = Null_Address or else Manifest (List, 8, Count'Access) /= 0 or else Count not in 1 .. 8 then
         Release;
         return "";
      end if;
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "Touch your Proton security key to sign in.");
      for I in Size range 0 .. Count - 1 loop
         D := New_Device;
         A := New_Assertion;
         if D = Null_Address or else A = Null_Address or else Set_RP (A, C.To_C (RP)) /= 0
           or else Set_Client (A, Client_Data'Address, Client_Data'Length) /= 0
           or else (Required and then Set_UV (A, 2) /= 0)
         then
            raise Invalid_Response;
         end if;
         for J in 1 .. Doc.Length (Allowed) loop
            declare
               Key : constant String := ID (J);
            begin
               if Allow (A, Key'Address, Key'Length) /= 0 then
                  raise Invalid_Response;
               end if;
            end;
         end loop;
         Opened := Open (D, Path (Device (List, I))) = 0;
         if Opened and then Timeout (D, 60_000) = 0 then
            declare
               Code : C.int := Get (D, A, Null_Address);
            begin
               if Code = 16#36# then
                  declare
                     PIN : String := Read_Secret ("Security key PIN") & ASCII.NUL;
                  begin
                     Code := Get (D, A, PIN'Address);
                     CryptoLib.Secure_Wipe.Wipe (PIN'Address, PIN'Length);
                  end;
                  exit when Code /= 0;
               end if;
               if Code = 0 then
                  Result := To_Unbounded_String
                    (Response ((if Credential_Length (A, 0) = 0 and then Doc.Length (Allowed) = 1 then ID (1)
                                else Copy (Credential (A, 0), Credential_Length (A, 0))),
                               Copy (Auth (A, 0), Auth_Length (A, 0)), Copy (Sig (A, 0), Sig_Length (A, 0))));
                  exit;
               end if;
            end;
         end if;
         if Opened then
            Opened := False;
            if Close (D) /= 0 then
               exit;
            end if;
         end if;
         Free_Assertion (A'Access);
         Free_Device (D'Access);
      end loop;
      Release;
      return To_String (Result);
   exception
      when others =>
         Release;
         raise;
   end Request;
begin
   if RP not in "proton.me" | "account.proton.me" or else Doc.Kind (Allowed) /= J.Array_Value
     or else Doc.Length (Allowed) not in 1 .. 64
   then
      return "";
   end if;
   if Authenticator /= null then
      declare
         Key, Data, Signature : Unbounded_String;
      begin
         Authenticator (RP, Client, Key, Data, Signature);
         return Response (To_String (Key), To_String (Data), To_String (Signature));
      end;
   end if;
   return Request;
exception
   when Runtime.Unavailable | Invalid_Response | Constraint_Error => return "";
end Hardware_Response;
