with Ada.Calendar;
with Ada.Calendar.Formatting;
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

   function Timestamp return Octets is
      use Ada.Calendar;
   begin
      return BE (Offset ((Clock - Formatting.Time_Of (1970, 1, 1)) - 0.5), 4);
   end Timestamp;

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
      Base : constant String := Encode (Data);
      Result : Unbounded_String := To_Unbounded_String ("-----BEGIN PGP " & Kind & "-----" & ASCII.LF & ASCII.LF);
      I : Positive := Base'First;
   begin
      while I <= Base'Last loop
         Append (Result, Base (I .. Integer'Min (Base'Last, I + 63)) & ASCII.LF);
         I := I + 64;
      end loop;
      return To_String (Result) & "-----END PGP " & Kind & "-----" & ASCII.LF;
   end Armor;

   function Signature_Packet (Item : Key; Data : Octets; Kind : Byte; Extra : Octets := [1 .. 0 => 0]) return Octets is
      Fields : constant Octets := [5, 2] & Timestamp & Extra;
      Header : constant Octets := [4, Kind, 22, 10] & BE (Fields'Length, 2) & Fields;
      Context : Hash.SHA512_Context;
      Digest : Octets (1 .. 64);
      Sig : Octets (1 .. 64);
   begin
      Hash.Initialize_SHA512 (Context);
      Hash.Update (Context, Data);
      Hash.Update (Context, Header & [4, 255] & BE (Header'Length, 4));
      Digest := Octets (Hash.Finalize (Context));
      if not Item.Ready or else CryptoLib.Ed25519.Sign (Item.Signing_Seed, Item.Public, Digest, Sig)
        /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      return Packet (2, Header & [0, 10, 9, 16] & Item.Primary_ID & Digest (1 .. 2)
                     & MPI (Sig (1 .. 32)) & MPI (Sig (33 .. 64)));
   end Signature_Packet;

   function Sign (Item : Key; Data : String) return String is
     (Armor ("SIGNATURE", Signature_Packet (Item, To_Bytes (Data), 0)));

   function Wrap (Random : in out Source; Recipient : Key; Value : Secret) return Octets is
      Ephemeral : Secret := Draw (Random, 32);
      Public, Target, Shared : Curve.Public_Key;
      KEK, Input, Output : Block;
      Data : Octets (1 .. 48);
      Sum : Offset := 0;
   begin
      if not Recipient.Ready or else Curve.Compute_Raw (Curve.Public_Key (Ephemeral),
          [1 => 9, others => 0], Public) /= CryptoLib.Errors.Ok
        or else Curve.Compute_Raw (Curve.Public_Key (Recipient.Scalar), [1 => 9, others => 0], Target)
          /= CryptoLib.Errors.Ok
        or else Curve.Compute_Raw (Curve.Public_Key (Ephemeral), Target, Shared) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      Wipe (Ephemeral);
      KEK := Octets (Hash.SHA256 ([0, 0, 0, 1] & Octets (Shared) & DH_OID & [18, 3, 1, 8, 7]
                                  & To_Bytes ("Anonymous Sender    ") & Recipient.Fingerprint)) (1 .. 16);
      Curve.Clear (Shared);
      for C of Value loop
         Sum := Sum + Offset (C);
      end loop;
      Data := [1 .. 8 => 166] & [9] & Value & BE (Sum, 2) & [1 .. 5 => 5];
      for Round in 0 .. 5 loop
         for I in Offset range 1 .. 5 loop
            Input := Data (1 .. 8) & Data (8 * I + 1 .. 8 * I + 8);
            if CryptoLib.Ciphers.Encrypt_CBC_Raw ("aes128-cbc", KEK, Zero, Input, Output) /= CryptoLib.Errors.Ok then
               raise Invalid;
            end if;
            Output (8) := Output (8) xor Byte (5 * Offset (Round) + I);
            Data (1 .. 8) := Output (1 .. 8);
            Data (8 * I + 1 .. 8 * I + 8) := Output (9 .. 16);
         end loop;
      end loop;
      Wipe (KEK);
      Wipe (Input);
      Wipe (Output);
      return Packet (1, [3] & Recipient.Fingerprint (13 .. 20) & [18, 1, 7, 64] & Octets (Public) & [48] & Data);
   end Wrap;

   procedure Seal_In_Place (Random : in out Source; K : Secret; Plain : in out Octets) is
      Prefix : constant Block := Draw (Random, 16);
   begin
      Plain (1 .. 18) := Prefix & Prefix (15 .. 16);
      Plain (Plain'Last - 21 .. Plain'Last - 20) := [211, 20];
      Plain (Plain'Last - 19 .. Plain'Last) := Octets (Hash.SHA1 (Plain (1 .. Plain'Last - 20)));
      Apply_CFB (K, Zero, Plain, Encrypt => True);
   end Seal_In_Place;

   function Encrypted (Random : in out Source; K : Secret; Payload : Octets) return Octets is
      Plain : Octets (1 .. Payload'Length + 40);
   begin
      Plain (19 .. Plain'Last - 22) := Payload;
      Seal_In_Place (Random, K, Plain);
      return Packet (18, [1] & Plain);
   end Encrypted;

   function Literal (Value : Octets) return Octets is
     (Packet (11, [98, 0, 0, 0, 0, 0] & Value));

   function Message (Random : in out Source; Recipient : Key; Payload : Octets) return String is
      K : Secret := Draw (Random, 32);
   begin
      return Result : constant String := Armor ("MESSAGE", Wrap (Random, Recipient, K)
                                               & Encrypted (Random, K, Payload)) do
         Wipe (K);
      end return;
   end Message;

   function Enclose (Random : in out Source; Recipient : Key; Data : String) return String is
     (Message (Random, Recipient, Literal (To_Bytes (Data))));

   function Seal (Random : in out Source; Recipient, Signer : Key; Data : String) return String is
      Value : constant Octets := To_Bytes (Data);
   begin
      return Message (Random, Recipient, Packet (4, [3, 0, 10, 22] & Signer.Primary_ID & [1])
                      & Literal (Value) & Signature_Packet (Signer, Value, 0));
   end Seal;

   function Protected_Key
     (Random : in out Source; Tag : Byte; Public, Private_Value : Octets; Password : String) return Octets
   is
      Salt : constant Octets := Draw (Random, 8);
      IV : constant Block := Draw (Random, 16);
      Cost : constant Byte := 224;
      Derived : Secret := S2K (Password, Salt, Cost);
      Raw : Octets := MPI (Private_Value);
      Secret_Data : Octets := Raw & Octets (Hash.SHA1 (Raw));
   begin
      Wipe (Raw);
      Apply_CFB (Derived, IV, Secret_Data, Encrypt => True);
      Wipe (Derived);
      return Packet (Tag, Public & [254, 9, 3, 8] & Salt & [Cost] & IV & Secret_Data);
   end Protected_Key;

   procedure Generate
     (Random : in out Source; Parent, Signer : Key; Node : out Key; Data : out Node_Data)
   is
      Password : String := Passphrase (Random);
      Created : constant Octets := Timestamp;
      Identity : constant Octets := To_Bytes ("Drive node");
      DH : Curve.Public_Key;
      Scalar : Secret;
   begin
      Clear (Node);
      Node.Signing_Seed := Draw (Random, 32);
      Node.Scalar := Draw (Random, 32);
      Node.Scalar (1) := Node.Scalar (1) and 248;
      Node.Scalar (32) := (Node.Scalar (32) and 127) or 64;
      for I in Scalar'Range loop
         Scalar (I) := Node.Scalar (33 - I);
      end loop;
      if CryptoLib.Ed25519.Public_Key_From_Seed (Node.Signing_Seed, Node.Public) /= CryptoLib.Errors.Ok
        or else Curve.Compute_Raw (Curve.Public_Key (Node.Scalar), [1 => 9, others => 0], DH) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      declare
         Primary : constant Octets := [4] & Created & [22] & Ed_OID & [1, 7, 64] & Node.Public;
         Sub : constant Octets := [4] & Created & [18] & DH_OID & [1, 7, 64] & Octets (DH) & [3, 1, 8, 7];
         P : constant Octets := [153, 0, 51] & Primary;
         S : constant Octets := [153, 0, 56] & Sub;
      begin
         Node.Primary_ID := Octets (Hash.SHA1 (P)) (13 .. 20);
         Node.Fingerprint := Octets (Hash.SHA1 (S));
         Node.Ready := True;
         Data.Private_Key := To_Unbounded_String (Armor ("PRIVATE KEY BLOCK",
           Protected_Key (Random, 5, Primary, Node.Signing_Seed, Password) & Packet (13, Identity)
           & Signature_Packet (Node, P & [180] & BE (Identity'Length, 4) & Identity, 19,
                               [2, 27, 3, 3, 11, 9, 7, 3, 21, 10, 8, 2, 30, 1])
           & Protected_Key (Random, 7, Sub, Scalar, Password)
           & Signature_Packet (Node, P & S, 24, [2, 27, 12])));
      end;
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

   procedure New_Content
     (Random : in out Source; Node : Key; Item : out Content_Key; Packet, Signature : out Unbounded_String) is
   begin
      Item.Value := Draw (Random, 32);
      Item.Ready := True;
      Packet := To_Unbounded_String (Encode (Wrap (Random, Node, Item.Value)));
      Signature := To_Unbounded_String (Sign (Node, From_Bytes (Item.Value)));
   end New_Content;

   procedure Encrypt_Block
     (Random : in out Source; Node, Signer : Key; Content : Content_Key;
      Plain : String; Wire, Signature : out Unbounded_String)
   is
      type Buffer is access Octets;
      procedure Free is new Ada.Unchecked_Deallocation (Octets, Buffer);
      Data : Buffer;
      Header : constant Octets := Packet_Header (11, Plain'Length + 6) & [98, 0, 0, 0, 0, 0];
      First : constant Offset := 19 + Header'Length;
      Pos : Offset := 1;
   begin
      if not Content.Ready or else Plain'Length > Max_Block_Size then
         raise Invalid;
      end if;
      --  Sign the literal bytes before encrypting the same heap buffer.
      Data := new Octets (1 .. Plain'Length + Header'Length + 40);
      Data (19 .. First - 1) := Header;
      for I in Plain'Range loop
         Data (First + Offset (I - Plain'First)) := Character'Pos (Plain (I));
      end loop;
      Signature := To_Unbounded_String (Armor ("MESSAGE", Wrap (Random, Node, Content.Value)
        & Encrypted (Random, Content.Value, Literal (Signature_Packet (Signer, Data (First .. Data'Last - 22), 0)))));
      Seal_In_Place (Random, Content.Value, Data.all);
      Wire := To_Unbounded_String (From_Bytes (Packet_Header (18, Data'Length + 1) & [1]));
      while Pos <= Data'Last loop
         declare
            Last : constant Offset := Offset'Min (Data'Last, Pos + 65_535);
         begin
            Append (Wire, From_Bytes (Data (Pos .. Last)));
            Pos := Last + 1;
         end;
      end loop;
      Free (Data);
   exception
      when others =>
         if Data /= null then
            Wipe (Data.all);
            Free (Data);
         end if;
         raise;
   end Encrypt_Block;
end Writer;
