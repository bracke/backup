with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with CryptoLib.Ciphers;
with CryptoLib.Constant_Time;
with CryptoLib.Curve25519;
with CryptoLib.Ed25519;
with CryptoLib.Errors;
with CryptoLib.Hashes;
with CryptoLib.Secure_Wipe;

package body Proton_Drive.OpenPGP is
   use Ada.Streams;
   use Ada.Strings.Unbounded;
   use type CryptoLib.Errors.Status;
   package Hash renames CryptoLib.Hashes;
   package Curve renames CryptoLib.Curve25519;
   subtype Byte is Stream_Element;
   subtype Offset is Stream_Element_Offset;
   subtype Block is Octets (1 .. 16);
   subtype Secret is Octets (1 .. 32);
   Invalid : exception;
   Zero : constant Block := [others => 0];
   Ed_OID : constant Octets := [9, 43, 6, 1, 4, 1, 218, 71, 15, 1];
   DH_OID : constant Octets := [10, 43, 6, 1, 4, 1, 151, 85, 1, 5, 1];

   procedure Wipe (Data : out Octets) is
   begin
      CryptoLib.Secure_Wipe.Wipe (Data'Address, Data'Length);
   end Wipe;

   procedure Clear (Item : out Key) is
   begin
      Wipe (Item.Signing_Seed);
      Wipe (Item.Scalar);
      Item.Public := [others => 0];
      Item.Primary_ID := [others => 0];
      Item.Fingerprint := [others => 0];
      Item.Ready := False;
   end Clear;

   function Dearmor (Armor, Kind : String) return Octets is
      Start : Positive := Armor'First;
      Data : Unbounded_String;
      function Line return String is
         First : constant Positive := Start;
         Last : Natural;
      begin
         if First > Armor'Last then
            raise Invalid;
         end if;
         while Start <= Armor'Last and then Armor (Start) /= ASCII.LF loop
            Start := Start + 1;
         end loop;
         Last := Start - 1;
         Start := Start + 1;
         if Last >= First and then Armor (Last) = ASCII.CR then
            Last := Last - 1;
         end if;
         return Armor (First .. Last);
      end Line;
   begin
      if Armor'Length > 65_536 or else Line /= "-----BEGIN PGP " & Kind & "-----" then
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
            Part : constant String := Line;
         begin
            exit when Part = "-----END PGP " & Kind & "-----";
            if Part'Length = 5 and then Part (Part'First) = '=' then
               if Line /= "-----END PGP " & Kind & "-----" then
                  raise Invalid;
               end if;
               exit;
            end if;
            Append (Data, Part);
         end;
      end loop;
      if Start <= Armor'Last then
         raise Invalid;
      end if;
      return Decode_Base64 (To_String (Data));
   end Dearmor;

   function Verify_Packet (Signer, Data, Packet : Octets; Kind : Byte) return Boolean is
      function U16 (Pos : Offset) return Offset is
        (Offset (Packet (Pos)) * 256 + Offset (Packet (Pos + 1)));
      Last : constant Offset := 8 + U16 (7);
      Count : constant Offset := Last - 2;
      Pos : Offset := Last + 3 + U16 (Last + 1);
      Sig : Octets (1 .. 64) := [others => 0];
      function Digest return Octets is
         Trailer : constant Octets := Packet (3 .. Last) & [4, 255, 0, 0, 0, Stream_Element (Count)];
         SHA256 : Hash.SHA256_Context;
         SHA512 : Hash.SHA512_Context;
      begin
         case Packet (6) is
            when 8 =>
               Hash.Initialize_SHA256 (SHA256);
               Hash.Update (SHA256, Data);
               Hash.Update (SHA256, Trailer);
               return Octets (Hash.Finalize (SHA256));
            when 10 =>
               Hash.Initialize_SHA512 (SHA512);
               Hash.Update (SHA512, Data);
               Hash.Update (SHA512, Trailer);
               return Octets (Hash.Finalize (SHA512));
            when others => raise Invalid;
         end case;
      end Digest;
   begin
      if Packet (1) /= 16#C2# or else Packet (2) >= 192
        or else Offset (Packet (2)) + 2 /= Packet'Length
        or else Packet (3 .. 5) /= [4, Kind, 22]
      then
         return False;
      end if;
      declare
         Hash : constant Octets := Digest;
      begin
         if Packet (Pos .. Pos + 1) /= Hash (1 .. 2) then
            return False;
         end if;
         Pos := Pos + 2;
         for I in Offset range 1 .. 2 loop
            declare
               Size : constant Offset := (U16 (Pos) + 7) / 8;
            begin
               if Size not in 1 .. 32 then
                  return False;
               end if;
               Pos := Pos + 2;
               Sig (I * 32 - Size + 1 .. I * 32) := Packet (Pos .. Pos + Size - 1);
               Pos := Pos + Size;
            end;
         end loop;
         return Pos = Packet'Last + 1 and then CryptoLib.Ed25519.Verify (Signer, Sig, Hash) = CryptoLib.Errors.Ok;
      end;
   end Verify_Packet;

   function Verify (Item : Key; Text, Signature : String) return Boolean is
   begin
      if not Item.Ready then
         return False;
      end if;
      declare
         Packet : constant Octets := Dearmor (Signature, "SIGNATURE");
      begin
         return Packet (4) in 0 .. 1 and then Verify_Packet (Item.Public, To_Bytes (Text), Packet, Packet (4));
      end;
   exception
      when Invalid | Constraint_Error => return False;
   end Verify;

   --  Only bounded new-format packets are accepted for account keys/tokens.
   procedure Next (Data : Octets; Pos : in out Offset; Tag : out Byte; First, Last : out Offset) is
      Size : Offset;
   begin
      if Data (Pos) < 192 then
         raise Invalid;
      end if;
      Tag := Data (Pos) mod 64;
      Size := Offset (Data (Pos + 1));
      Pos := Pos + 2;
      if Size in 192 .. 223 then
         Size := (Size - 192) * 256 + Offset (Data (Pos)) + 192;
         Pos := Pos + 1;
      elsif Size = 255 then
         Size := 0;
         for I in 1 .. 4 loop
            Size := Size * 256 + Offset (Data (Pos));
            Pos := Pos + 1;
         end loop;
      elsif Size >= 224 then
         raise Invalid;
      end if;
      First := Pos;
      Last := Pos + Size - 1;
      if Last > Data'Last or else Size = 0 then
         raise Invalid;
      end if;
      Pos := Last + 1;
   end Next;

   procedure Apply_CFB (K, IV : Octets; Data : in out Octets; Encrypt : Boolean := False) is
      package AES renames CryptoLib.Ciphers;
      Context : AES.Cipher_State;
      Feedback : Block := IV;
      Mask : Block := Zero;
      J : Offset := 1;
      C : Byte;
   begin
      if AES.Initialize (Context, "aes256-cbc", AES.Client_To_Server, K, Zero) /= CryptoLib.Errors.Ok then
         raise Invalid;
      end if;
      for I in Data'Range loop
         if J = 1 then
            --  Cancel the previous CBC output to encrypt the CFB feedback
            --  block directly, keeping the expanded key across blocks.
            for Index in Feedback'Range loop
               Feedback (Index) := Feedback (Index) xor Mask (Index);
            end loop;
            if AES.Encrypt (Context, Feedback, Mask) /= CryptoLib.Errors.Ok then
               raise Invalid;
            end if;
         end if;
         C := Data (I);
         Data (I) := C xor Mask (J);
         Feedback (J) := (if Encrypt then Data (I) else C);
         J := J mod 16 + 1;
      end loop;
      AES.Reset (Context);
      Wipe (Mask);
   exception
      when others =>
         AES.Reset (Context);
         Wipe (Mask);
         raise;
   end Apply_CFB;

   function Decrypt_CFB (K, IV, Data : Octets) return Octets is
      Result : Octets (1 .. Data'Length) := Data;
   begin
      Apply_CFB (K, IV, Result);
      return Result;
   end Decrypt_CFB;

   function S2K (Password : String; Salt : Octets; Cost : Byte) return Secret is
      Pattern : Octets := Salt & To_Bytes (Password);
      Buffer : Octets (1 .. 16_384);
      Count : Offset := Offset'Max (Pattern'Length, (16 + Offset (Cost mod 16)) * 2 ** (Natural (Cost / 16) + 6));
      Used : constant Offset := Buffer'Length / Pattern'Length * Pattern'Length;
      Context : Hash.SHA256_Context;
   begin
      for I in 1 .. Used loop
         Buffer (I) := Pattern (Pattern'First + (I - 1) mod Pattern'Length);
      end loop;
      Hash.Initialize_SHA256 (Context);
      while Count > 0 loop
         declare
            Size : constant Offset := Offset'Min (Used, Count);
         begin
            Hash.Update (Context, Buffer (1 .. Size));
            Count := Count - Size;
         end;
      end loop;
      Wipe (Buffer);
      Wipe (Pattern);
      return Octets (Hash.Finalize (Context));
   end S2K;

   procedure Extract (Packet : Octets; Password : String; Item : in out Key; Primary : Boolean) is
      P : constant Offset := Packet'First;
      Public_Length : constant Offset := (if Primary then 51 else 56);
      Start : constant Offset := P + Public_Length;
      Protection : constant Octets := [254, 9, 3, 8];
      Material : Secret;
      Derived : Secret;
      Public : Secret;
   begin
      if Packet (P) /= 4 or else Packet (Start .. Start + 3) /= Protection
        or else Packet'Length not in Public_Length + 52 .. Public_Length + 83
      then
         raise Invalid;
      end if;
      if Primary then
         if Packet (P + 5 .. P + 18) /= [22] & Ed_OID & [1, 7, 64] then
            raise Invalid;
         end if;
         Item.Public := Packet (P + 19 .. P + 50);
         Item.Primary_ID := Octets (Hash.SHA1 ([153, 0, 51] & Packet (P .. Start - 1))) (13 .. 20);
      else
         if Packet (P + 5 .. P + 19) /= [18] & DH_OID & [1, 7, 64]
           or else Packet (P + 52 .. P + 55) /= [3, 1, 8, 7]
         then
            raise Invalid;
         end if;
         Item.Fingerprint := Octets (Hash.SHA1 ([153, 0, 56] & Packet (P .. Start - 1)));
      end if;
      Derived := S2K (Password, Packet (Start + 4 .. Start + 11), Packet (Start + 12));
      declare
         Plain : Octets := Decrypt_CFB (Derived, Packet (Start + 13 .. Start + 28),
                                        Packet (Start + 29 .. Packet'Last));
         Size : constant Offset := Plain'Length - 22;
      begin
         Wipe (Derived);
         if (Offset (Plain (1)) * 256 + Offset (Plain (2)) + 7) / 8 /= Size
           or else not CryptoLib.Constant_Time.Equal
             (Octets (Hash.SHA1 (Plain (1 .. Size + 2))), Plain (Size + 3 .. Plain'Last))
         then
            Wipe (Plain);
            raise Invalid;
         end if;
         Material := [others => 0];
         Material (33 - Size .. 32) := Plain (3 .. Size + 2);
         Wipe (Plain);
      end;
      if Primary then
         Item.Signing_Seed := Material;
         Wipe (Material);
         if CryptoLib.Ed25519.Public_Key_From_Seed (Item.Signing_Seed, Public) /= CryptoLib.Errors.Ok
           or else Public /= Item.Public
         then
            raise Invalid;
         end if;
      else
         for I in Item.Scalar'Range loop
            Item.Scalar (I) := Material (33 - I);
         end loop;
         Wipe (Material);
         declare
            Actual : Curve.Public_Key;
         begin
            if Curve.Compute_Raw (Curve.Public_Key (Item.Scalar), [1 => 9, others => 0], Actual) /= CryptoLib.Errors.Ok
              or else Octets (Actual) /= Packet (P + 20 .. P + 51)
            then
               raise Invalid;
            end if;
         end;
      end if;
   end Extract;

   function Unlock (Armor, Password : String; Item : out Key) return Boolean is
      Tag : Byte;
      First, Last : Offset;
      Pos : Offset := 1;
      Primary, Subkey : Boolean := False;
      Primary_Packet : Octets (1 .. 51);
      Subkey_Packet : Octets (1 .. 56);
   begin
      Clear (Item);
      if Password'Length not in 1 .. 1024 then
         return False;
      end if;
      declare
         Data : constant Octets := Dearmor (Armor, "PRIVATE KEY BLOCK");
      begin
         while Pos <= Data'Last loop
            Next (Data, Pos, Tag, First, Last);
            if Tag = 5 and then not Primary then
               Extract (Data (First .. Last), Password, Item, True);
               Primary_Packet := Data (First .. First + 50);
               Primary := True;
            elsif Tag = 7 and then Primary and then not Subkey then
               Extract (Data (First .. Last), Password, Item, False);
               Subkey_Packet := Data (First .. First + 55);
               Subkey := True;
            elsif Tag = 2 and then Subkey and then Data (First + 1) = 16#18# then
               declare
                  Packet : constant Octets (1 .. Last - First + 3) := Data (First - 2 .. Last);
               begin
                  if not Verify_Packet (Item.Public, [153, 0, 51] & Primary_Packet & [153, 0, 56] & Subkey_Packet,
                                        Packet, 16#18#)
                  then
                     raise Invalid;
                  end if;
                  Item.Ready := True;
               end;
            elsif Tag = 2 and then Data (First + 1) in 16#20# | 16#28# then
               raise Invalid;
            elsif Tag not in 2 | 13 then
               raise Invalid;
            end if;
         end loop;
      end;
      if not Item.Ready then
         Clear (Item);
         return False;
      end if;
      return True;
   exception
      when Invalid | Constraint_Error =>
         Clear (Item);
         return False;
   end Unlock;

   --  RFC 6637 ECDH with the legacy Curve25519 profile and RFC 3394
   --  AES-128 key unwrap. Only AES-256 data session keys are accepted.
   procedure Session_Key (Item : Key; Packet : Octets; Result : out Secret) is
      P : constant Offset := Packet'First;
      Shared : Curve.Public_Key;
      KEK : Block;
      Data : Octets (1 .. 48);
      Input, Output : Block;
      Sum : Natural := 0;
   begin
      if Packet'Length /= 94 or else Packet (P) /= 3 or else Packet (P + 1 .. P + 8) /= Item.Fingerprint (13 .. 20)
        or else Packet (P + 9 .. P + 12) /= [18, 1, 7, 64] or else Packet (P + 45) /= 48
        or else Curve.Compute_Raw (Curve.Public_Key (Item.Scalar), Curve.Public_Key (Packet (P + 13 .. P + 44)),
                                   Shared) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      KEK := Octets (Hash.SHA256 ([0, 0, 0, 1] & Octets (Shared) & DH_OID & [18, 3, 1, 8, 7]
                                   & To_Bytes ("Anonymous Sender    ") & Item.Fingerprint)) (1 .. 16);
      Curve.Clear (Shared);
      Data := Packet (P + 46 .. Packet'Last);
      for Round in reverse 0 .. 5 loop
         for I in reverse Offset range 1 .. 5 loop
            Input := Data (1 .. 8) & Data (8 * I + 1 .. 8 * I + 8);
            Input (8) := Input (8) xor Byte (5 * Offset (Round) + I);
            if CryptoLib.Ciphers.Decrypt_CBC_Raw ("aes128-cbc", KEK, Zero, Input, Output) /= CryptoLib.Errors.Ok then
               raise Invalid;
            end if;
            Data (1 .. 8) := Output (1 .. 8);
            Data (8 * I + 1 .. 8 * I + 8) := Output (9 .. 16);
         end loop;
      end loop;
      Wipe (KEK);
      Wipe (Input);
      Wipe (Output);
      for C of Data (10 .. 41) loop
         Sum := Sum + Natural (C);
      end loop;
      if not CryptoLib.Constant_Time.Equal (Data (1 .. 8), [1 .. 8 => 166])
        or else Data (9) /= 9 or else Sum /= Natural (Data (42)) * 256 + Natural (Data (43))
        or else Data (44 .. 48) /= [1 .. 5 => 5]
      then
         Wipe (Data);
         raise Invalid;
      end if;
      Result := Data (10 .. 41);
      Wipe (Data);
   end Session_Key;

   procedure Clear (Item : out Content_Key) is
   begin
      Wipe (Item.Value);
      Item.Ready := False;
   end Clear;

   function Unlock_Content (Node : Key; Packet, Signature : String; Item : out Content_Key) return Boolean is
      Pos : Offset := 1;
      First, Last : Offset;
      Tag : Byte;
   begin
      Clear (Item);
      if not Node.Ready or else Packet'Length /= 128 then
         return False;
      end if;
      declare
         Wire : constant Octets := Decode_Base64 (Packet);
      begin
         Next (Wire, Pos, Tag, First, Last);
         if Tag /= 1 or else Last /= Wire'Last then
            return False;
         end if;
         Session_Key (Node, Wire (First .. Last), Item.Value);
         if not Verify (Node, From_Bytes (Item.Value), Signature) then
            raise Invalid;
         end if;
         Item.Ready := True;
         return True;
      end;
   exception
      when Invalid | Constraint_Error =>
         Clear (Item);
         return False;
   end Unlock_Content;

   function Read_Block
     (Item : Content_Key; Data : String; Digest : String;
      Write : not null access function (Data : Octets) return Boolean) return Boolean
   is
      type Buffer is access Octets;
      procedure Free is new Ada.Unchecked_Deallocation (Octets, Buffer);
      Wire : Buffer;
      Pos : Offset := 1;
      First, Last, Start, Finish : Offset;
      Tag : Byte;
      OK : Boolean;

      procedure Release is
      begin
         if Wire /= null then
            Wipe (Wire.all);
            Free (Wire);
         end if;
      end Release;
   begin
      if not Item.Ready or else Digest'Length /= 32 or else Data'Length not in 50 .. Max_Wire_Size then
         return False;
      end if;
      Wire := new Octets (1 .. Data'Length);
      for I in Data'Range loop
         Wire (Offset (I - Data'First + 1)) := Character'Pos (Data (I));
      end loop;
      if Octets (Hash.SHA256 (Wire.all)) /= To_Bytes (Digest) then
         raise Invalid;
      end if;
      Next (Wire.all, Pos, Tag, First, Last);
      if Tag /= 18 or else Last /= Wire'Last or else Wire (First) /= 1 or else Last - First < 48 then
         raise Invalid;
      end if;
      Start := First + 1;
      Finish := Last - 22;
      --  RFC 4880 SEIPD v1 uses full-block CFB with no resynchronization.
      Apply_CFB (Item.Value, Zero, Wire (Start .. Last));
      if Wire (Start + 14 .. Start + 15) /= Wire (Start + 16 .. Start + 17)
        or else Wire (Finish + 1 .. Finish + 2) /= [211, 20]
        or else not CryptoLib.Constant_Time.Equal
          (Octets (Hash.SHA1 (Wire (Start .. Finish + 2))), Wire (Finish + 3 .. Last))
      then
         raise Invalid;
      end if;
      Pos := Start + 18;
      Next (Wire.all, Pos, Tag, First, Last);
      if Tag /= 11 or else Last /= Finish or else Last - First < 5 or else Wire (First) /= 98 then
         raise Invalid;
      end if;
      First := First + 6 + Offset (Wire (First + 1));
      if First > Last + 1 or else Last - First + 1 > Max_Block_Size then
         raise Invalid;
      end if;
      OK := Write (Wire (First .. Last));
      Release;
      return OK;
   exception
      when Invalid | Constraint_Error =>
         Release;
         return False;
      when others =>
         Release;
         raise;
   end Read_Block;

   function Open_Message
     (Item, Signer : Key; Armor : String; Token : out Unbounded_String; Signed : Boolean) return Boolean
   is
      K : Secret;
      Pos : Offset := 1;
      First, Last : Offset;
      Tag : Byte;
      Signature_Type, Hash_Algorithm : Byte := 0;
   begin
      Token := Null_Unbounded_String;
      if not Item.Ready or else not Signer.Ready then
         return False;
      end if;
      declare
         Data : constant Octets := Dearmor (Armor, "MESSAGE");
      begin
         Next (Data, Pos, Tag, First, Last);
         if Tag /= 1 then
            raise Invalid;
         end if;
         Session_Key (Item, Data (First .. Last), K);
         Next (Data, Pos, Tag, First, Last);
         if Tag /= 18 or else Last /= Data'Last or else Data (First) /= 1 or else Last - First not in 49 .. 4096 then
            raise Invalid;
         end if;
         declare
            Plain : Octets := Decrypt_CFB (K, Zero, Data (First + 1 .. Last));
            End_Data : constant Offset := Plain'Last - 22;
         begin
            Wipe (K);
            if Plain (15 .. 16) /= Plain (17 .. 18) or else Plain (End_Data + 1 .. End_Data + 2) /= [211, 20]
              or else not CryptoLib.Constant_Time.Equal
                (Octets (Hash.SHA1 (Plain (1 .. End_Data + 2))), Plain (End_Data + 3 .. Plain'Last))
            then
               Wipe (Plain);
               raise Invalid;
            end if;
            Pos := 19;
            Next (Plain, Pos, Tag, First, Last);
            if Signed then
               --  One v3 one-pass signature followed by literal data.
               if Tag /= 4 or else Last - First /= 12 or else Plain (First) /= 3
                 or else Plain (First + 1) not in 0 .. 1 or else Plain (First + 3) /= 22
                 or else Plain (Last) /= 1
               then
                  raise Invalid;
               end if;
               Signature_Type := Plain (First + 1);
               Hash_Algorithm := Plain (First + 2);
               Next (Plain, Pos, Tag, First, Last);
            end if;
            if Tag /= 11 or else Last - First < 6 then
               raise Invalid;
            end if;
            First := First + 6 + Offset (Plain (First + 1));
            if First > Last then
               raise Invalid;
            end if;
            if Signed then
               declare
                  Signature : constant Octets (1 .. End_Data - Last) := Plain (Last + 1 .. End_Data);
               begin
                  if Signature'Length < 8 or else Signature (4 .. 6) /= [Signature_Type, 22, Hash_Algorithm]
                    or else not Verify_Packet (Signer.Public, Plain (First .. Last), Signature, Signature_Type)
                  then
                     raise Invalid;
                  end if;
               end;
            elsif Last /= End_Data then
               raise Invalid;
            end if;
            Token := To_Unbounded_String (From_Bytes (Plain (First .. Last)));
            Wipe (Plain);
         exception
            when others =>
               Wipe (Plain);
               raise;
         end;
      end;
      return True;
   exception
      when Invalid | Constraint_Error =>
         Wipe (K);
         return False;
   end Open_Message;

   function Open_Token (Item : Key; Armor : String; Token : out Unbounded_String) return Boolean is
     (Open_Message (Item, Item, Armor, Token, Signed => False));

   function Open_Signed (Item, Signer : Key; Armor : String; Value : out Unbounded_String) return Boolean is
     (Open_Message (Item, Signer, Armor, Value, Signed => True));
   package body Writer is separate;
end Proton_Drive.OpenPGP;
