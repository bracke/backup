with Http_Client.Auth;
separate (Proton_Drive.OpenPGP)
package body Writer is
   subtype Source is CryptoLib.Random.Random_Source;
   function Draw (Random : in out Source; Size : Offset) return Octets is
      Result : Octets (1 .. Size);
   begin
      if CryptoLib.Random.Fill (Random, Result) /= CryptoLib.Errors.Ok then
         raise Invalid;
      end if;
      return Result;
   end Draw;

   function Encode (Value : Octets) return String is
     (Http_Client.Auth.Base64_Encode (From_Bytes (Value)));

   function Passphrase (Random : in out Source) return String is (Encode (Draw (Random, 32)));

   function BE (Value : Offset; Size : Offset) return Octets is
      Result : Octets (1 .. Size);
      N : Offset := Value;
   begin
      for I in reverse Result'Range loop
         Result (I) := Byte (N mod 256);
         N := N / 256;
      end loop;
      if N /= 0 then
         raise Invalid;
      end if;
      return Result;
   end BE;

   function Timestamp return Octets is (BE (Epoch_Seconds, 4));

   function Packet_Header (Tag : Byte; N : Offset) return Octets is
   begin
      if N < 192 then
         return [192 + Tag, Byte (N)];
      elsif N < 8384 then
         return [192 + Tag, Byte (192 + (N - 192) / 256), Byte ((N - 192) mod 256)];
      else
         return [192 + Tag, 255] & BE (N, 4);
      end if;
   end Packet_Header;

   function Packet (Tag : Byte; Value : Octets) return Octets is
     (Packet_Header (Tag, Value'Length) & Value);

   function MPI (Value : Octets) return Octets is
      I : Offset := Value'First;
      Bits : Offset := 0;
      Top : Byte;
   begin
      while I <= Value'Last and then Value (I) = 0 loop
         I := I + 1;
      end loop;
      if I > Value'Last then
         raise Invalid;
      end if;
      Top := Value (I);
      while Top /= 0 loop
         Bits := Bits + 1;
         Top := Top / 2;
      end loop;
      return BE (Bits + 8 * (Value'Last - I), 2) & Value (I .. Value'Last);
   end MPI;

   function Armor (Kind : String; Data : Octets) return String is
      Result : Unbounded_String := To_Unbounded_String ("-----BEGIN PGP " & Kind & "-----" & ASCII.LF & ASCII.LF);
      I : Offset := Data'First;
   begin
      --  Each complete group of 48 octets produces one unpadded 64-column line.
      while I <= Data'Last loop
         Append (Result, Encode (Data (I .. Offset'Min (Data'Last, I + 47))) & ASCII.LF);
         I := I + 48;
      end loop;
      return To_String (Result) & "-----END PGP " & Kind & "-----" & ASCII.LF;
   end Armor;

   function Signature_Packet (Item : Key; Data : Octets; Kind : Byte; Extra : Octets := [1 .. 0 => 0]) return Octets is
      Fields : constant Octets := [5, 2] & Timestamp & Extra;
      Header : constant Octets :=
        (if Item.Is_V6 then [6, Kind, 27, 10] & BE (Fields'Length + 35, 4)
           & Fields & [34, 33, 6] & Item.Modern.Fingerprint
         else [4, Kind, 22, 10] & BE (Fields'Length, 2) & Fields);
      Salt : Secret;
      Context : Hash.SHA512_Context;
      Digest : Octets (1 .. 64);
      Sig : Octets (1 .. 64);
   begin
      Hash.Initialize_SHA512 (Context);
      if Item.Is_V6 then
         declare
            Random : Source;
         begin
            CryptoLib.Random.Initialize_Production (Random);
            Salt := Draw (Random, 32);
            Hash.Update (Context, Salt);
         end;
      end if;
      Hash.Update (Context, Data);
      Hash.Update (Context, Header & [Header (Header'First), 255] & BE (Header'Length, 4));
      Digest := Octets (Hash.Finalize (Context));
      if not Item.Ready or else CryptoLib.Ed25519.Sign (Item.Signing_Seed, Item.Public, Digest, Sig)
        /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      if Item.Is_V6 then
         return Packet (2, Header & [0, 0, 0, 0] & Digest (1 .. 2) & [32] & Salt & Sig);
      end if;
      return Packet (2, Header & [0, 10, 9, 16] & Item.Primary_ID & Digest (1 .. 2)
                     & MPI (Sig (1 .. 32)) & MPI (Sig (33 .. 64)));
   end Signature_Packet;

   function Sign (Item : Key; Data : String) return String is
      --  An upload manifest can exceed the task stack. Hash its existing
      --  storage directly, without allocating a second manifest-sized array.
      Value : constant Octets (1 .. Data'Length) with Import, Address => Data'Address;
   begin
      return Armor ("SIGNATURE", Signature_Packet (Item, Value, 0));
   end Sign;

   function Wrap_For
     (Random : in out Source; Target : Curve.Public_Key; Fingerprint : Octets; Value : Secret;
      AEAD : Boolean := False) return Octets
   is
      Ephemeral : Secret := Draw (Random, 32);
      Public, Shared : Curve.Public_Key;
      KEK, Input, Output : Block;
      Modern : constant Boolean := Fingerprint'Length = 32;
      Blocks : constant Offset := (if Modern then 4 else 5);
      Data : Octets (1 .. 8 * (Blocks + 1));
      Sum : Offset := 0;
   begin
      if Curve.Compute_Raw (Curve.Public_Key (Ephemeral), [1 => 9, others => 0], Public) /= CryptoLib.Errors.Ok
        or else Curve.Compute_Raw (Curve.Public_Key (Ephemeral), Target, Shared) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      Wipe (Ephemeral);
      if Modern then
         Derive_X25519 (Octets (Public), Octets (Target), Octets (Shared), KEK);
         Data := [1 .. 8 => 166] & Value;
      else
         KEK := Octets (Hash.SHA256 ([0, 0, 0, 1] & Octets (Shared) & DH_OID & [18, 3, 1, 8, 7]
                                     & To_Bytes ("Anonymous Sender    ") & Fingerprint)) (1 .. 16);
         for C of Value loop
            Sum := Sum + Offset (C);
         end loop;
         Data := [1 .. 8 => 166] & [9] & Value & BE (Sum, 2) & [1 .. 5 => 5];
      end if;
      Curve.Clear (Shared);
      for Round in 0 .. 5 loop
         for I in Offset range 1 .. Blocks loop
            Input := Data (1 .. 8) & Data (8 * I + 1 .. 8 * I + 8);
            if CryptoLib.Ciphers.Encrypt_CBC_Raw ("aes128-cbc", KEK, Zero, Input, Output) /= CryptoLib.Errors.Ok then
               raise Invalid;
            end if;
            Output (8) := Output (8) xor Byte (Blocks * Offset (Round) + I);
            Data (1 .. 8) := Output (1 .. 8);
            Data (8 * I + 1 .. 8 * I + 8) := Output (9 .. 16);
         end loop;
      end loop;
      Wipe (KEK);
      Wipe (Input);
      Wipe (Output);
      if AEAD then
         if not Modern then
            raise Invalid;
         end if;
         return Packet (1, [6, 33, 6] & Fingerprint & [25] & Octets (Public) & [40] & Data);
      elsif Modern then
         return Packet (1, [3] & Fingerprint (1 .. 8) & [25] & Octets (Public) & [41, 9] & Data);
      end if;
      return Packet (1, [3] & Fingerprint (13 .. 20) & [18, 1, 7, 64] & Octets (Public) & [48] & Data);
   exception
      when others =>
         Wipe (Ephemeral);
         Curve.Clear (Shared);
         Wipe (KEK);
         Wipe (Input);
         Wipe (Output);
         Wipe (Data);
         raise;
   end Wrap_For;

   function Wrap
     (Random : in out Source; Recipient : Key; Value : Secret; AEAD : Boolean := False) return Octets
   is
      Target : Curve.Public_Key;
   begin
      if not Recipient.Ready or else Curve.Compute_Raw (Curve.Public_Key (Recipient.Scalar),
          [1 => 9, others => 0], Target) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      if Recipient.Is_V6 then
         return Wrap_For (Random, Target, Recipient.Modern.Subkey_Fingerprint, Value, AEAD);
      end if;
      return Wrap_For (Random, Target, Recipient.Fingerprint, Value, AEAD);
   end Wrap;

   function Context_Field (Context : String) return Octets is
     (BE (9 + Context_Name'Length + Context'Length, 1) & [148, 128, 0, 0, 0]
      & BE (Context_Name'Length, 2) & BE (Context'Length, 2) & To_Bytes (Context_Name) & To_Bytes (Context));

   function Sign_Key_List (Item : Key; Data : String) return String is
      Field : Octets := Context_Field (Key_List_Context);
   begin
      Field (Field'First + 1) := 20; --  Noncritical notation for compatibility with older readers.
      return Armor ("SIGNATURE", Signature_Packet (Item, To_Bytes (Data), 1, Field));
   end Sign_Key_List;

   function Invite
     (Random : in out Source; Owner : Key; Passphrase_Message, Recipient_Armor, Email : String;
      Packet, Signature : out Unbounded_String) return Boolean
   is
      Target : Curve.Public_Key;
      Fingerprint : Secret;
      Size : Offset;
      Modes : Preferences;
      AEAD : Boolean;
      K : Secret;
      First, Last : Offset;
   begin
      Packet := Null_Unbounded_String;
      Signature := Null_Unbounded_String;
      if not Owner.Ready then
         return False;
      end if;
      Recipient_Key (Recipient_Armor, Email, Target, Fingerprint, Size, Modes);
      declare
         Data : Octets := Dearmor (Passphrase_Message, "MESSAGE");
      begin
         Message_Key (Owner, Data, K, AEAD, First, Last);
         if AEAD and then (Last - First < 68 or else Data (First + 1) /= 9
                              or else Data (First + 2) not in Mode_Set'Range
                              or else not Modes.Supported (Data (First + 2)))
         then
            raise Invalid;
         end if;
      end;
      declare
         Wire : constant Octets := Wrap_For (Random, Target, Fingerprint (1 .. Size), K, AEAD);
         Signed : constant Octets := Signature_Packet (Owner, Wire, 0, Context_Field (Inviter_Context));
      begin
         Wipe (K);
         if not Verify_With_Key (Owner, Wire, Signed, 0, Inviter_Context) then
            return False;
         end if;
         Packet := To_Unbounded_String (Encode (Wire));
         Signature := To_Unbounded_String (Encode (Signed));
      end;
      return True;
   exception
      when Invalid | Constraint_Error =>
         Wipe (K);
         return False;
   end Invite;

   function Accept_Invitation
     (Recipient : Key; Inviter_Armor, Email, Packet, Signature : String;
      Acceptance : out Unbounded_String) return Boolean
   is
      Inviter : Key;
      Pos : Offset := 1;
      First, Last : Offset;
      Tag : Byte;
      K : Secret;
   begin
      Acceptance := Null_Unbounded_String;
      if not Recipient.Ready or else not Session_Length (Packet'Length)
        or else Signature'Length not in 1 .. 4096
        or else not Import_Signer (Inviter_Armor, Email, Inviter)
      then
         return False;
      end if;
      declare
         Wire : constant Octets := Decode_Base64 (Packet);
         Signed : constant Octets := Decode_Base64 (Signature);
      begin
         Next (Wire, Pos, Tag, First, Last);
         if Tag /= 1 or else Last /= Wire'Last or else Encode (Wire) /= Packet or else Encode (Signed) /= Signature
           or else not Verify_With_Key (Inviter, Wire, Signed, 0, Inviter_Context)
         then
            return False;
         end if;
         Session_Key (Recipient, Wire (First .. Last), K);
      end;
      declare
         Signed : constant Octets := Signature_Packet (Recipient, K, 0, Context_Field (Member_Context));
      begin
         if not Verify_With_Key (Recipient, K, Signed, 0, Member_Context) then
            raise Invalid;
         end if;
         Wipe (K);
         Acceptance := To_Unbounded_String (Encode (Signed));
      end;
      return True;
   exception
      when Invalid | Constraint_Error =>
         Wipe (K);
         return False;
   end Accept_Invitation;

   procedure Seal_In_Place (Random : in out Source; K : Secret; Plain : in out Octets) is
      Prefix : constant Block := Draw (Random, 16);
   begin
      Plain (1 .. 18) := Prefix & Prefix (15 .. 16);
      Plain (Plain'Last - 21 .. Plain'Last - 20) := [211, 20];
      Plain (Plain'Last - 19 .. Plain'Last) := Octets (Hash.SHA1 (Plain (1 .. Plain'Last - 20)));
      Apply_CFB (K, Zero, Plain, Encrypt => True);
   end Seal_In_Place;

   AEAD_Chunk : constant Offset := 65_536;

   function AEAD_Size (Length : Offset) return Offset is
     (52 + Length + 16 * ((Length + AEAD_Chunk - 1) / AEAD_Chunk));

   --  RFC 9580 section 5.13.2. Each packet gets a fresh salt, even when
   --  a file revision reuses the same content key for multiple blocks.
   procedure Seal_Message
     (Random : in out Source; K : Secret; Payload : Octets; Wire : out Octets; Mode : Byte)
   is
      Info : constant Octets := [16#D2#, 2, 9, Mode, 10];
      Salt : constant Secret := Draw (Random, 32);
      Derived : Octets (1 .. 24 + Nonce_Size (Mode));
      Pos : Offset := Payload'First;
      Dest : Offset := Wire'First + 36;
      Index : Offset := 0;
      procedure Emit (Plain, AAD : Octets) is
         Last : constant Offset := Dest + Plain'Length + 15;
      begin
         Process_AEAD (Mode, Derived (1 .. 32), Derived (33 .. Derived'Last) & Counter_Bytes (Index),
                       AAD, Plain, Wire (Dest .. Last), Encrypt => True);
         Index := Index + 1;
         Dest := Last + 1;
      end Emit;
   begin
      if Payload'Length = 0 or else Wire'Length /= AEAD_Size (Payload'Length)
        or else CryptoLib.HKDF.Derive (CryptoLib.HKDF.SHA256, Salt, K, Info, Derived) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      Wire (Wire'First .. Dest - 1) := Info (Info'First + 1 .. Info'Last) & Salt;
      while Pos <= Payload'Last loop
         declare
            Last : constant Offset := Offset'Min (Payload'Last, Pos + AEAD_Chunk - 1);
         begin
            Emit (Payload (Pos .. Last), Info);
            Pos := Last + 1;
         end;
      end loop;
      Emit ([1 .. 0 => 0], Info & Counter_Bytes (Payload'Length));
      Wipe (Derived);
   exception
      when others =>
         Wipe (Derived);
         raise;
   end Seal_Message;

   function Encrypted
     (Random : in out Source; K : Secret; Payload : Octets; Mode : Byte) return Octets
   is
      Plain : Octets (1 .. Payload'Length + 40);
   begin
      if Mode /= 0 then
         declare
            Wire : Octets (1 .. AEAD_Size (Payload'Length));
         begin
            Seal_Message (Random, K, Payload, Wire, Mode);
            return Packet (18, Wire);
         end;
      end if;
      Plain (19 .. Plain'Last - 22) := Payload;
      Seal_In_Place (Random, K, Plain);
      return Packet (18, [1] & Plain);
   end Encrypted;

   function Literal (Value : Octets) return Octets is
     (Packet (11, [98, 0, 0, 0, 0, 0] & Value));

   function Message (Random : in out Source; Recipient : Key; Payload : Octets; Mode : Byte) return String is
      K : Secret := Draw (Random, 32);
   begin
      return Result : constant String := Armor
        ("MESSAGE", Wrap (Random, Recipient, K, Mode /= 0) & Encrypted (Random, K, Payload, Mode)) do
         Wipe (K);
      end return;
   exception
      when others =>
         Wipe (K);
         raise;
   end Message;

   function Enclose (Random : in out Source; Recipient : Key; Data : String) return String is
     (Message (Random, Recipient, Literal (To_Bytes (Data)), Recipient.Modern.Modes.Preferred));

   function Enclose_Link_Password (Random : in out Source; Recipient : Key; Data : String) return String is
     (Message (Random, Recipient, Literal (To_Bytes (Data)), 0));

   function Seal (Random : in out Source; Recipient, Signer : Key; Data : String) return String is
      Value : constant Octets (1 .. Data'Length) with Import, Address => Data'Address;
      Signature : constant Octets := Signature_Packet (Signer, Value, 0);
      Header : constant Octets :=
        (if Signer.Is_V6 then
            Packet (4, [6, 0, 10, 27, 32] & Signature (Signature'Last - 95 .. Signature'Last - 64)
                    & Signer.Modern.Fingerprint & [1])
         else Packet (4, [3, 0, 10, 22] & Signer.Primary_ID & [1]))
        & Packet_Header (11, Value'Length + 6) & [98, 0, 0, 0, 0, 0];
      Size : constant Offset := Header'Length + Value'Length + Signature'Length + 40;
      type Buffer is access Octets;
      procedure Free is new Ada.Unchecked_Deallocation (Octets, Buffer);
      Wire, Payload : Buffer;
      K : Secret := Draw (Random, 32);
      procedure Release is
      begin
         Wipe (K);
         if Payload /= null then
            Wipe (Payload.all);
            Free (Payload);
         end if;
         if Wire /= null then
            Wipe (Wire.all);
            Free (Wire);
         end if;
      end Release;
   begin
      if Recipient.Modern.Modes.Preferred /= 0 then
         declare
            N : constant Offset := AEAD_Size (Size - 40);
            Prefix : constant Octets := Wrap (Random, Recipient, K, AEAD => True) & Packet_Header (18, N);
         begin
            Payload := new Octets (1 .. Size - 40);
            Payload (1 .. Header'Length) := Header;
            Payload (Header'Length + 1 .. Header'Length + Value'Length) := Value;
            Payload (Header'Length + Value'Length + 1 .. Payload'Last) := Signature;
            Wire := new Octets (1 - Prefix'Length .. N);
            Wire (Wire'First .. 0) := Prefix;
            Seal_Message (Random, K, Payload.all, Wire (1 .. N), Recipient.Modern.Modes.Preferred);
            return Result : constant String := Armor ("MESSAGE", Wire.all) do
               Release;
            end return;
         end;
      end if;
      --  Keep the wrapped key and the encrypted packet in one heap buffer.
      --  Index 1 is the start of the CFB prefix expected by Seal_In_Place.
      declare
         Prefix : constant Octets := Wrap (Random, Recipient, K) & Packet_Header (18, Size + 1) & [1];
         First : constant Offset := 19 + Header'Length;
      begin
         Wire := new Octets (1 - Prefix'Length .. Size);
         Wire (Wire'First .. 0) := Prefix;
         Wire (19 .. First - 1) := Header;
         Wire (First .. First + Value'Length - 1) := Value;
         Wire (First + Value'Length .. Size - 22) := Signature;
         Seal_In_Place (Random, K, Wire (1 .. Size));
         return Result : constant String := Armor ("MESSAGE", Wire.all) do
            Release;
         end return;
      end;
   exception
      when others =>
         Release;
         raise;
   end Seal;

   function Protected_Key
     (Random : in out Source; Tag : Byte; Public, Private_Value : Octets; Password : String;
      Use_SHA512 : Boolean) return Octets
   is
      Salt : constant Octets := Draw (Random, 8);
      IV : constant Block := Draw (Random, 16);
      Cost : constant Byte := 224;
      Derived : Secret := S2K (Password, Salt, Cost, Use_SHA512);
      Raw : Octets := MPI (Private_Value);
      Secret_Data : Octets := Raw & Octets (Hash.SHA1 (Raw));
   begin
      Wipe (Raw);
      Apply_CFB (Derived, IV, Secret_Data, Encrypt => True);
      Wipe (Derived);
      return Packet (Tag, Public & [254, 9, 3, (if Use_SHA512 then 10 else 8)] & Salt & [Cost] & IV & Secret_Data);
   end Protected_Key;

   function Protected_V6_Key
     (Random : in out Source; Tag : Byte; Public : Octets; Private_Value : Secret; Password : String;
      Use_SHA512 : Boolean; Mode : Byte) return Octets
   is
      --  RFC 9580 section 5.5.3. Bind each secret to its own packet type
      --  and public key. The passphrase is generated from 32 random bytes.
      Packet_ID : constant Byte := 192 + Tag;
      Spec : constant Octets := [3, (if Use_SHA512 then 10 else 8)] & Draw (Random, 8) & [224];
      Nonce : constant Octets := Draw (Random, Nonce_Size (Mode));
      Derived, KEK : Secret;
      Ciphertext : Octets (1 .. 48);
   begin
      Derive_Protected_Key (Spec, Password, Derived);
      if CryptoLib.HKDF.Derive
        (CryptoLib.HKDF.SHA256, [1 .. 0 => 0], Derived, [Packet_ID, 6, 9, Mode], KEK) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      Process_AEAD (Mode, KEK, Nonce, [Packet_ID] & Public, Private_Value, Ciphertext, Encrypt => True);
      Wipe (Derived);
      Wipe (KEK);
      return Packet (Tag, Public & [253, 14 + Nonce'Length, 9, Mode, 11] & Spec & Nonce & Ciphertext);
   exception
      when others =>
         Wipe (Derived);
         Wipe (KEK);
         raise;
   end Protected_V6_Key;

   procedure Generate
     (Random : in out Source; Parent, Signer : Key; Node : out Key; Data : out Node_Data;
      Use_SHA512 : Boolean := False;
      User_ID : String := "Drive node"; Lifetime : Natural := 0)
   is
      Password : String := Passphrase (Random);
      Created : constant Octets := Timestamp;
      Identity : constant Octets := To_Bytes (User_ID);
      Expiry : constant Octets := (if Lifetime = 0 then [1 .. 0 => 0] else [5, 9] & BE (Offset (Lifetime), 4));
      DH : Curve.Public_Key;
      Scalar : Secret;

      Compression : constant Byte := Parent.Modern.Modes.Compression;
      Preference : constant Octets :=
        (if Compression = 0 then [1 .. 0 => 0] else [2, 22, Compression]);

      procedure Generate_V6 is
         Mode : constant Byte := Parent.Modern.Modes.Preferred;
         Primary : constant Octets := [6] & Created & [27, 0, 0, 0, 32] & Node.Public;
         Sub : constant Octets := [6] & Created & [25, 0, 0, 0, 32] & Octets (DH);
         P : constant Octets := [16#9B#, 0, 0, 0, 42] & Primary;
         S : constant Octets := [16#9B#, 0, 0, 0, 42] & Sub;
      begin
         Node.Is_V6 := True;
         Node.Modern.Public := Node.Public;
         Node.Modern.Fingerprint := Octets (Hash.SHA256 (P));
         Node.Modern.Created := U32 (Created, Created'First);
         Node.Modern.Encryption_Key := Octets (DH);
         Node.Modern.Subkey_Fingerprint := Octets (Hash.SHA256 (S));
         Node.Modern.Modes.Preferred := Mode;
         Node.Modern.Modes.Supported (Mode) := True;
         Node.Primary_ID := Node.Modern.Fingerprint (1 .. 8);
         Node.Ready := True;
         declare
            --  Key flags, hash preferences, features and the inherited AEAD mode
            --  belong to the direct key signature on a version 6 certificate.
            Direct : constant Octets := Signature_Packet
              (Node, P, 31, [2, 27, 3, 3, 21, 10, 8, 2, 30, 9, 3, 39, 9, Mode] & Preference & Expiry);
            Certified : constant Octets := Packet (13, Identity)
              & Signature_Packet (Node, P & [180] & BE (Identity'Length, 4) & Identity, 19);
            Binding : constant Octets := Signature_Packet (Node, P & S, 24, [2, 27, 12] & Expiry);
         begin
            Data.Public_Key := To_Unbounded_String (Armor ("PUBLIC KEY BLOCK",
              Packet (6, Primary) & Direct & Certified & Packet (14, Sub) & Binding));
            Data.Private_Key := To_Unbounded_String (Armor ("PRIVATE KEY BLOCK",
              Protected_V6_Key (Random, 5, Primary, Node.Signing_Seed, Password, Use_SHA512, Mode)
              & Direct & Certified
              & Protected_V6_Key (Random, 7, Sub, Node.Scalar, Password, Use_SHA512, Mode) & Binding));
         end;
      end Generate_V6;
   begin
      Clear (Node);
      Node.Signing_Seed := Draw (Random, 32);
      Node.Scalar := Draw (Random, 32);
      Node.Scalar (1) := Node.Scalar (1) and 248;
      Node.Scalar (32) := (Node.Scalar (32) and 127) or 64;
      if CryptoLib.Ed25519.Public_Key_From_Seed (Node.Signing_Seed, Node.Public) /= CryptoLib.Errors.Ok
        or else Curve.Compute_Raw (Curve.Public_Key (Node.Scalar), [1 => 9, others => 0], DH) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      Node.Modern.Modes.Compression := Compression;
      if Parent.Is_V6 and then Parent.Modern.Modes.Preferred /= 0 then
         Generate_V6;
      else
         for I in Scalar'Range loop
            Scalar (I) := Node.Scalar (33 - I);
         end loop;
         declare
            Primary : constant Octets := [4] & Created & [22] & Ed_OID & [1, 7, 64] & Node.Public;
            Sub : constant Octets := [4] & Created & [18] & DH_OID & [1, 7, 64] & Octets (DH) & [3, 1, 8, 7];
            P : constant Octets := [153, 0, 51] & Primary;
            S : constant Octets := [153, 0, 56] & Sub;
         begin
            Node.Primary_ID := Octets (Hash.SHA1 (P)) (13 .. 20);
            Node.Fingerprint := Octets (Hash.SHA1 (S));
            Node.Ready := True;
            declare
               Certified : constant Octets := Packet (13, Identity)
                 & Signature_Packet (Node, P & [180] & BE (Identity'Length, 4) & Identity, 19,
                                     [2, 27, 3, 3, 11, 9, 7, 3, 21, 10, 8, 2, 30, 1] & Preference & Expiry);
               Binding : constant Octets := Signature_Packet (Node, P & S, 24, [2, 27, 12] & Expiry);
            begin
               Data.Public_Key := To_Unbounded_String (Armor ("PUBLIC KEY BLOCK",
                 Packet (6, Primary) & Certified & Packet (14, Sub) & Binding));
               Data.Private_Key := To_Unbounded_String (Armor ("PRIVATE KEY BLOCK",
                 Protected_Key (Random, 5, Primary, Node.Signing_Seed, Password, Use_SHA512)
                 & Certified & Protected_Key (Random, 7, Sub, Scalar, Password, Use_SHA512) & Binding));
            end;
         end;
      end if;
      Data.Token := To_Unbounded_String (Enclose (Random, Parent, Password));
      Data.Token_Signature := To_Unbounded_String (Sign (Signer, Password));
      Wipe (Scalar);
      CryptoLib.Secure_Wipe.Wipe (Password'Address, Password'Length);
   exception
      when others =>
         Wipe (Scalar);
         CryptoLib.Secure_Wipe.Wipe (Password'Address, Password'Length);
         Clear (Node);
         raise;
   end Generate;

   procedure Share_Material
     (Random : in out Source; Parent, Node, Owner : Key;
      Name, Passphrase_Message : String; Data : out Node_Data;
      Name_Packet, Passphrase_Packet : out Unbounded_String)
   is
      Share : Key;
      K : Secret;
      Password, Checked : Unbounded_String;
      function Rewrap (Message : String) return Unbounded_String is
         Wire : Octets := Dearmor (Message, "MESSAGE");
         First, Last : Offset;
         AEAD : Boolean;
      begin
         Message_Key (Parent, Wire, K, AEAD, First, Last);
         return To_Unbounded_String (Encode (Wrap (Random, Share, K, AEAD)));
      end Rewrap;
   begin
      Generate (Random, Owner, Owner, Share, Data);
      if not Open_Token (Owner, To_String (Data.Token), Password)
        or else not Verify (Owner, To_String (Password), To_String (Data.Token_Signature))
      then
         raise Invalid;
      end if;
      --  Administrators can open the same passphrase through the node key.
      K := Draw (Random, 32);
      Data.Token := To_Unbounded_String
        (Armor ("MESSAGE", Wrap (Random, Owner, K)
                & (if Owner.Is_V6 = Node.Is_V6 and then Owner.Fingerprint = Node.Fingerprint
                     and then Owner.Modern.Subkey_Fingerprint = Node.Modern.Subkey_Fingerprint
                   then [1 .. 0 => 0] else Wrap (Random, Node, K))
                & Encrypted (Random, K, Literal (To_Bytes (To_String (Password))), 0)));
      if not Open_Token (Owner, To_String (Data.Token), Checked) or else Checked /= Password
        or else not Open_Token (Node, To_String (Data.Token), Checked) or else Checked /= Password
      then
         raise Invalid;
      end if;
      Password := Null_Unbounded_String;
      Name_Packet := Rewrap (Name);
      Passphrase_Packet := Rewrap (Passphrase_Message);
      Wipe (K);
      Clear (Share);
   exception
      when others =>
         Wipe (K);
         Clear (Share);
         raise;
   end Share_Material;

   function External_Signature (Owner : Key; Passphrase_Message, Email : String) return String is
      Context : constant String := "drive.share-member.external-invitation";
      Wire : Octets := Dearmor (Passphrase_Message, "MESSAGE");
      First, Last : Offset;
      AEAD : Boolean;
      K : Secret;
   begin
      Message_Key (Owner, Wire, K, AEAD, First, Last);
      declare
         Payload : Octets := To_Bytes (Email & "|" & Encode (K));
         Signed : constant Octets := Signature_Packet (Owner, Payload, 0, Context_Field (Context));
         Valid : constant Boolean := Verify_With_Key (Owner, Payload, Signed, 0, Context);
      begin
         Wipe (Payload);
         Wipe (K);
         return (if Valid then Encode (Signed) else "");
      end;
   exception
      when others =>
         Wipe (K);
         return "";
   end External_Signature;

   function Link_Password (Random : in out Source) return String is
      Alphabet : constant String := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
      Result : String (1 .. 12);
      N : Natural := 0;
   begin
      for Attempt in 1 .. 16 loop
         for B of Draw (Random, 16) loop
            if B < 248 then
               N := N + 1;
               Result (N) := Alphabet (1 + Natural (B) mod 62);
               if N = Result'Length then
                  return Result;
               end if;
            end if;
         end loop;
      end loop;
      raise Invalid;
   end Link_Password;

   function Password_Packet
     (Random : in out Source; Owner : Key; Passphrase_Message, Derived_Password : String) return String
   is
      Wire : Octets := Dearmor (Passphrase_Message, "MESSAGE");
      First, Last : Offset;
      AEAD : Boolean;
      K, Derived : Secret;
      Salt : constant Octets := Draw (Random, 8);
      Value : Octets (1 .. 33);
   begin
      if Derived_Password'Length /= 31 then
         return "";
      end if;
      Message_Key (Owner, Wire, K, AEAD, First, Last);
      Derived := S2K (Derived_Password, Salt, 224, False);
      --  OpenPGP v4 symmetric-key encrypted session key, AES-256 and SHA-256.
      Value := [9] & K;
      Wipe (K);
      Apply_CFB (Derived, Zero, Value, Encrypt => True);
      Wipe (Derived);
      return Encode (Packet (3, [4, 9, 3, 8] & Salt & [224] & Value));
   exception
      when others =>
         Wipe (K);
         Wipe (Value);
         Wipe (Derived);
         return "";
   end Password_Packet;

   procedure New_Content
     (Random : in out Source; Node : Key; Item : out Content_Key; Packet, Signature : out Unbounded_String) is
   begin
      Item.AEAD := Node.Modern.Modes.Preferred /= 0;
      Item.Value := Draw (Random, 32);
      Item.Ready := True;
      Packet := To_Unbounded_String (Encode (Wrap (Random, Node, Item.Value, Item.AEAD)));
      Signature := To_Unbounded_String (Sign (Node, From_Bytes (Item.Value)));
   end New_Content;

   --  Compress only the file's literal packet. Keep the original in place
   --  until a complete, strictly shorter replacement is available.
   procedure Compress_Literal (Method : Byte; Payload : in out Octets; Size : out Offset) is
      type Buffer is access Octets;
      procedure Free is new Ada.Unchecked_Deallocation (Octets, Buffer);
      Packed : Buffer;
      Source : Offset := Payload'First;
      Used : Offset := 0;

      procedure Release is
      begin
         if Packed /= null then
            Wipe (Packed.all);
            Free (Packed);
         end if;
      end Release;

      procedure Deflate is
         Filter : Zlib.Compression_Filter_Type;
         Consumed, Produced : Offset;
      begin
         Zlib.Deflate_Init (Filter, Mode => Zlib.Auto,
                            Header => (if Method = 1 then Zlib.Raw_Deflate else Zlib.Zlib_Header));
         while not Zlib.Compress_Stream_End (Filter) and then Used < Packed'Last loop
            Zlib.Compress (Filter, Payload (Source .. Payload'Last), Consumed,
                           Packed (Used + 1 .. Packed'Last), Produced, Zlib.Finish);
            if Consumed < Source and then Produced <= Used and then not Zlib.Compress_Stream_End (Filter) then
               raise Invalid;
            end if;
            Source := Consumed + 1;
            Used := Produced;
         end loop;
         Zlib.Compress_Close (Filter, Ignore_Error => Used = Packed'Last);
      exception
         when others =>
            Zlib.Compress_Close (Filter, Ignore_Error => True);
            raise;
      end Deflate;

      procedure Bzip is
         use type Zlib.Status_Code;
         Status : Zlib.Status_Code;
         procedure Read (Bytes : out Zlib.Byte_Array; Count : out Natural) is
         begin
            Count := Natural (Offset'Min (Bytes'Length, Payload'Last - Source + 1));
            for I in 1 .. Count loop
               Bytes (Bytes'First + I - 1) := Zlib.Byte (Payload (Source));
               Source := Source + 1;
            end loop;
         end Read;
         procedure Write (Bytes : Zlib.Byte_Array) is
         begin
            for B of Bytes loop
               exit when Used = Packed'Last;
               Used := Used + 1;
               Packed (Used) := Byte (B);
            end loop;
         end Write;
      begin
         Zlib.Compress_Stream (Zlib.BZip2_Stream, Read'Access, Write'Access, Status);
         if Status /= Zlib.Ok then
            raise Invalid;
         end if;
      end Bzip;
   begin
      Size := Payload'Length;
      if Method = 0 then
         return;
      end if;
      Packed := new Octets (1 .. Size);
      case Method is
         when 1 | 2 => Deflate;
         when 3 => Bzip;
         when others => raise Invalid;
      end case;
      declare
         Header : constant Octets := Packet_Header (8, Used + 1) & [Method];
         Start : constant Offset := Payload'First + Header'Length;
      begin
         if Used + Header'Length < Size then
            if Source /= Payload'Last + 1 or else Used = 0 then
               raise Invalid;
            end if;
            Payload (Payload'First .. Start - 1) := Header;
            Payload (Start .. Start + Used - 1) := Packed (1 .. Used);
            Size := Header'Length + Used;
         end if;
      end;
      Release;
   exception
      when others =>
         Release;
         raise;
   end Compress_Literal;

   procedure Encrypt_Block
     (Random : in out Source; Node, Signer : Key; Content : Content_Key;
      Plain : String; Wire, Signature : out Unbounded_String)
   is
      type Buffer is access Octets;
      procedure Free is new Ada.Unchecked_Deallocation (Octets, Buffer);
      Data, Ciphertext : Buffer;
      Size, Finish : Offset;
      Header : constant Octets := Packet_Header (11, Plain'Length + 6) & [98, 0, 0, 0, 0, 0];
      First : constant Offset := 19 + Header'Length;
      Pos : Offset := 1;
   begin
      if not Content.Ready or else Plain'Length > Max_Block_Size
        or else (Content.AEAD and then Node.Modern.Modes.Preferred = 0)
      then
         raise Invalid;
      end if;
      --  Sign the literal bytes before encrypting the same heap buffer.
      Data := new Octets (1 .. Plain'Length + Header'Length + 40);
      Data (19 .. First - 1) := Header;
      for I in Plain'Range loop
         Data (First + Offset (I - Plain'First)) := Character'Pos (Plain (I));
      end loop;
      Signature := To_Unbounded_String
        (Armor ("MESSAGE", Wrap (Random, Node, Content.Value, Content.AEAD)
          & Encrypted (Random, Content.Value, Literal (Signature_Packet (Signer, Data (First .. Data'Last - 22), 0)),
                       (if Content.AEAD then Node.Modern.Modes.Preferred else 0))));
      Compress_Literal (Node.Modern.Modes.Compression, Data (19 .. Data'Last - 22), Size);
      if Content.AEAD then
         Ciphertext := new Octets (1 .. AEAD_Size (Size));
         Seal_Message (Random, Content.Value, Data (19 .. 18 + Size), Ciphertext.all,
                       Node.Modern.Modes.Preferred);
         Wipe (Data.all);
         Free (Data);
         Data := Ciphertext;
         Ciphertext := null;
         Finish := Data'Last;
         Wire := To_Unbounded_String (From_Bytes (Packet_Header (18, Finish)));
      else
         Finish := Size + 40;
         Wipe (Data (Finish + 1 .. Data'Last));
         Seal_In_Place (Random, Content.Value, Data (1 .. Finish));
         Wire := To_Unbounded_String (From_Bytes (Packet_Header (18, Finish + 1) & [1]));
      end if;
      while Pos <= Finish loop
         declare
            Last : constant Offset := Offset'Min (Finish, Pos + 65_535);
         begin
            Append (Wire, From_Bytes (Data (Pos .. Last)));
            Pos := Last + 1;
         end;
      end loop;
      Free (Data);
   exception
      when others =>
         Free (Ciphertext);
         if Data /= null then
            Wipe (Data.all);
            Free (Data);
         end if;
         raise;
   end Encrypt_Block;
end Writer;
