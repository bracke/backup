with Ada.Strings.Fixed;
with CryptoLib.Bcrypt;
with CryptoLib.Bignum;
with CryptoLib.Constant_Time;
with Proton_Drive.OpenPGP;
with CryptoLib.Errors;
with CryptoLib.Hashes;
with CryptoLib.Modexp;
with CryptoLib.Secure_Wipe;
with Http_Client.Auth;

package body Proton_Drive.SRP is
   use Ada.Streams;
   use type CryptoLib.Errors.Status;
   package BN renames CryptoLib.Bignum;
   subtype Bytes is Stream_Element_Array;
   subtype Offset is Stream_Element_Offset;
   subtype Number is Bytes (1 .. 256);
   Invalid : exception;

   function Encode (Value : Bytes) return String is
     (Http_Client.Auth.Base64_Encode (From_Bytes (Value)));

   --  The Ed25519 public key from ProtonMail/go-srp GetModulusKey,
   --  key ID 350585C4E9518F26. Never take the trust anchor from the peer.
   Signer : constant Bytes := Decode_Base64 ("FurWXXwjTemqjD7CXjXVyKf0of7n9CtmL8v9enkzggE=");

   function Modulus (Message : String) return Number is
      Pos : Positive := Message'First;
      function Line return String is
         Start : constant Positive := Pos;
         Last : Natural;
      begin
         if Pos > Message'Last then
            raise Invalid;
         end if;
         while Pos <= Message'Last and then Message (Pos) /= ASCII.LF loop
            Pos := Pos + 1;
         end loop;
         Last := Pos - 1;
         if Last >= Start and then Message (Last) = ASCII.CR then
            Last := Last - 1;
         end if;
         Pos := Pos + 1;
         return Message (Start .. Last);
      end Line;
      Data : Ada.Strings.Unbounded.Unbounded_String;
   begin
      if Line /= "-----BEGIN PGP SIGNED MESSAGE-----" or else Line not in "Hash: SHA256" | "Hash: SHA512"
        or else Line /= ""
      then
         raise Invalid;
      end if;
      declare
         Text : constant Encoded_Value := Line;
      begin
         if Line /= "-----BEGIN PGP SIGNATURE-----" then
            raise Invalid;
         end if;
         loop
            declare
               Header : constant String := Line;
            begin
               exit when Header = "";
               if Ada.Strings.Fixed.Index (Header, ": ") = 0 then
                  raise Invalid;
               end if;
            end;
         end loop;
         loop
            declare
               Chunk : constant String := Line;
            begin
               exit when Chunk = "-----END PGP SIGNATURE-----";
               if Chunk'Length = 5 and then Chunk (Chunk'First) = '=' then
                  if Line /= "-----END PGP SIGNATURE-----" then
                     raise Invalid;
                  end if;
                  exit;
               end if;
               Ada.Strings.Unbounded.Append (Data, Chunk);
            end;
         end loop;
         if Pos <= Message'Last or else not OpenPGP.Verify_Packet
           (Signer, To_Bytes (Text), Decode_Base64 (Ada.Strings.Unbounded.To_String (Data)), 1)
         then
            raise Invalid;
         end if;
         return Decode_Base64 (Text);
      end;
   end Modulus;

   function Bcrypt_Hash (Password : String; Salt : Bytes) return CryptoLib.Bcrypt.Hash_String is
      Hash : CryptoLib.Bcrypt.Hash_String;
   begin
      if Password'Length not in 1 .. CryptoLib.Bcrypt.Maximum_Password_Length or else Salt'Length /= 16
        or else CryptoLib.Bcrypt.Hash (To_Bytes (Password), Salt, 10, Hash) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      Hash (3) := 'y';
      return Hash;
   end Bcrypt_Hash;

   function Key_Password (Password, Encoded_Salt : String) return String is
   begin
      if Encoded_Salt'Length /= 24 then
         return "";
      end if;
      return Bcrypt_Hash (Password, Decode_Base64 (Encoded_Salt)) (30 .. 60);
   exception
      when Invalid | Constraint_Error => return "";
   end Key_Password;

   --  Only the wire representation is little endian.
   function Flip (Data : Number) return Number is
      Output : Number;
   begin
      for I in Output'Range loop
         Output (I) := Data (257 - I);
      end loop;
      return Output;
   end Flip;

   function Expand (Data : Bytes) return Number is
      Output : Number;
   begin
      for I in Offset range 0 .. 3 loop
         Output (I * 64 + 1 .. I * 64 + 64) :=
           Bytes (CryptoLib.Hashes.SHA512 (Data & Stream_Element (I)));
      end loop;
      return Output;
   end Expand;

   function Reduced (Data, N : Bytes) return Number is
      Value : Number;
      OK : Boolean;
   begin
      BN.Mod_Reduce (Data, N, Value, OK);
      if not OK then
         raise Invalid;
      end if;
      return Value;
   end Reduced;

   function Verifier (Password, Salt, Signed_Modulus : String) return String is
      G : constant Number := [256 => 2, others => 0];
      N, X : Number;
   begin
      N := Flip (Modulus (Signed_Modulus));
      if N (1) < 128 or else N (256) mod 8 /= 3 then
         return "";
      end if;
      X := Flip (Expand (To_Bytes (Bcrypt_Hash (Password, Decode_Base64 (Salt) & To_Bytes ("proton"))) & Flip (N)));
      return Result : constant String := Encode (Flip (CryptoLib.Modexp.Mod_Exp (G, X, N))) do
         CryptoLib.Secure_Wipe.Wipe (X'Address, 256);
      end return;
   exception
      when others =>
         CryptoLib.Secure_Wipe.Wipe (X'Address, 256);
         return "";
   end Verifier;

   function Generate
     (Version : Natural;
      Password, Salt, Signed_Modulus, Server_Ephemeral : String;
      Random : in out CryptoLib.Random.Random_Source;
      Result : out Proofs) return Boolean
   is
      G : constant Number := [256 => 2, others => 0];
      N, Order, B, K, A_Wire, U, Proof : Number;
      Secret, X, Exponent, Base, Shared : Number;
      procedure Wipe is
         use CryptoLib.Secure_Wipe;
      begin
         Wipe (Secret'Address, 256);
         Wipe (X'Address, 256);
         Wipe (Exponent'Address, 256);
         Wipe (Base'Address, 256);
         Wipe (Shared'Address, 256);
      end Wipe;
   begin
      Result := (others => <>);
      if Version not in 3 .. 4 or else Salt'Length /= 16 or else Server_Ephemeral'Length /= 344
        or else Signed_Modulus'Length not in 500 .. 4096
      then
         return False;
      end if;
      N := Flip (Modulus (Signed_Modulus));
      Order := BN.Subtract_Small (N, 1);
      B := Flip (Decode_Base64 (Server_Ephemeral));
      if N (1) < 128 or else N (256) mod 8 /= 3 or else BN.Compare (B, [1]) <= 0 or else BN.Compare (B, Order) >= 0 then
         return False;
      end if;
      K := Reduced (Flip (Expand (Flip (G) & Flip (N))), N);
      if BN.Compare (K, [1]) <= 0 or else BN.Compare (K, Order) >= 0 then
         return False;
      end if;
      for Attempt in 1 .. 128 loop
         if CryptoLib.Random.Fill (Random, Secret) /= CryptoLib.Errors.Ok then
            raise Invalid;
         end if;
         exit when BN.Compare (Secret, [16, 0]) > 0 and then BN.Compare (Secret, Order) < 0;
         if Attempt = 128 then
            raise Invalid;
         end if;
      end loop;
      A_Wire := Flip (CryptoLib.Modexp.Mod_Exp (G, Secret, N));
      U := Flip (Expand (A_Wire & Flip (B)));
      if BN.Is_Zero (U) then
         raise Invalid;
      end if;
      X := Flip (Expand (To_Bytes (Bcrypt_Hash (Password, Decode_Base64 (Salt) & To_Bytes ("proton"))) & Flip (N)));
      Base := Reduced (BN.Subtract (BN.Add (N, B), CryptoLib.Modexp.Mod_Mul
                       (K, CryptoLib.Modexp.Mod_Exp (G, X, N), N)), N);
      if BN.Is_Zero (Base) then
         raise Invalid;
      end if;
      Exponent := Reduced (BN.Add (BN.Multiply (U, X), Secret), Order);
      Shared := Flip (CryptoLib.Modexp.Mod_Exp (Base, Exponent, N));
      Proof := Expand (A_Wire & Flip (B) & Shared);
      Result := (Encode (A_Wire), Encode (Proof), Encode (Expand (A_Wire & Proof & Shared)), True);
      Wipe;
      return True;
   exception
      when Invalid | Constraint_Error =>
         Wipe;
         return False;
      when others =>
         Wipe;
         raise;
   end Generate;

   function Client_Ephemeral (Item : Proofs) return Encoded_Value is (Item.Public);
   function Client_Proof (Item : Proofs) return Encoded_Value is (Item.Client);
   function Accept_Server (Item : Proofs; Proof : String) return Boolean is
     (Item.Valid and then Proof'Length = 344
      and then CryptoLib.Constant_Time.Equal (To_Bytes (Item.Server), To_Bytes (Proof)));
end Proton_Drive.SRP;
