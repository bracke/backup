separate (Proton_Drive.OpenPGP)
procedure Process_AEAD
  (Mode : Byte; K : Secret; Nonce, AAD, Input : Octets; Output : out Octets; Encrypt : Boolean := False)
is
   Last : constant Offset := Output'Last - (if Encrypt then 16 else 0);
   --  OpenPGP fixes the authentication tag at 128 bits for all three modes.
   --  CBC with one block and a zero IV exposes the AES block permutation.
   function AES (Input : Block; Inverse : Boolean := False) return Block is
      Result : Block;
      Status : CryptoLib.Errors.Status;
   begin
      if Inverse then
         Status := CryptoLib.Ciphers.Decrypt_CBC_Raw ("aes256-cbc", K, Zero, Input, Result);
      else
         Status := CryptoLib.Ciphers.Encrypt_CBC_Raw ("aes256-cbc", K, Zero, Input, Result);
      end if;
      if Status /= CryptoLib.Errors.Ok then
         raise Invalid;
      end if;
      return Result;
   end AES;

   function Mix (A, B : Block) return Block is
      Result : Block;
   begin
      for I in Result'Range loop
         Result (I) := A (I) xor B (I);
      end loop;
      return Result;
   end Mix;

   function Double (Value : Block) return Block is
      Result : Block;
      Carry : Byte := 0;
   begin
      for I in reverse Value'Range loop
         Result (I) := Value (I) * 2 + Carry;
         Carry := Value (I) / 128;
      end loop;
      Result (16) := Result (16) xor (Carry * 16#87#);
      return Result;
   end Double;

   function Pad (Data : Octets) return Block is
      Result : Block := Zero;
   begin
      Result (1 .. Data'Length) := Data;
      Result (Data'Length + 1) := 128;
      return Result;
   end Pad;

   procedure Authenticate (Tag : Block) is
   begin
      if Encrypt then
         Output (Last + 1 .. Output'Last) := Tag;
      elsif not CryptoLib.Constant_Time.Equal (Tag, Input (Input'Last - 15 .. Input'Last)) then
         raise Invalid;
      end if;
   end Authenticate;

   --  EAX authenticates three domain-separated CMACs. Check the combined
   --  tag before applying counter mode, including for the empty final chunk.
   procedure Process_EAX is
      K1 : constant Block := Double (AES (Zero));
      K2 : constant Block := Double (K1);

      function MAC (Domain : Byte; Data : Octets) return Block is
         State : Block := [16 => Domain, others => 0];
         P : Offset := Data'First;
      begin
         if Data'Length = 0 then
            return AES (Mix (State, K1));
         end if;
         State := AES (State);
         while Data'Last - P >= 16 loop
            State := AES (Mix (State, Data (P .. P + 15)));
            P := P + 16;
         end loop;
         if Data'Last - P = 15 then
            return AES (Mix (State, Mix (Data (P .. Data'Last), K1)));
         end if;
         return AES (Mix (State, Mix (Pad (Data (P .. Data'Last)), K2)));
      end MAC;

      Counter : Block := MAC (0, Nonce);
      Stream : Block;
      P : Offset := Output'First;
      Carry : Natural;
   begin
      if not Encrypt then
         Authenticate (Mix (Counter, Mix (MAC (1, AAD), MAC (2, Input (Input'First .. Input'Last - 16)))));
      end if;
      while P <= Last loop
         Stream := AES (Counter);
         for I in 0 .. Offset'Min (15, Last - P) loop
            Output (P + I) := Input (Input'First + (P - Output'First) + I) xor Stream (1 + I);
         end loop;
         Carry := 1;
         for I in reverse Counter'Range loop
            Carry := Carry + Natural (Counter (I));
            Counter (I) := Byte (Carry mod 256);
            Carry := Carry / 256;
         end loop;
         P := P + 16;
      end loop;
      Wipe (Stream);
      if Encrypt then
         Authenticate (Mix (MAC (0, Nonce), Mix (MAC (1, AAD), MAC (2, Output (Output'First .. Last)))));
      end if;
   end Process_EAX;

   --  RFC 7253 sections 4.1 and 4.3, specialized to a 15-byte OpenPGP nonce.
   procedure Process_OCB is
      Star : constant Block := AES (Zero);
      Dollar : constant Block := Double (Star);
      L : array (0 .. 18) of Block;

      function Mask (Index : Positive) return Block is
         N : Positive := Index;
         Zeros : Natural := 0;
      begin
         while N mod 2 = 0 loop
            Zeros := Zeros + 1;
            N := N / 2;
         end loop;
         return L (Zeros);
      end Mask;

      function Initial_Offset return Block is
         Input : Block := [1] & Nonce;
         Bottom : constant Offset := Offset (Input (16) mod 64);
         Skip : constant Offset := Bottom / 8;
         Bits : constant Natural := Natural (Bottom mod 8);
         Stretch : Octets (1 .. 24);
         Result : Block;
      begin
         Input (16) := Input (16) and 16#C0#;
         Stretch (1 .. 16) := AES (Input);
         for I in 1 .. 8 loop
            Stretch (16 + Offset (I)) := Stretch (Offset (I)) xor Stretch (Offset (I) + 1);
         end loop;
         for I in Result'Range loop
            Result (I) := Byte ((Natural (Stretch (I + Skip)) * 2 ** Bits
                                 + Natural (Stretch (I + Skip + 1)) / 2 ** (8 - Bits)) mod 256);
         end loop;
         return Result;
      end Initial_Offset;

      function Header_Hash return Block is
         Sum, Delta_Block : Block := Zero;
         P : Offset := AAD'First;
         Index : Positive := 1;
      begin
         while AAD'Last - P >= 15 loop
            Delta_Block := Mix (Delta_Block, Mask (Index));
            Sum := Mix (Sum, AES (Mix (AAD (P .. P + 15), Delta_Block)));
            Index := Index + 1;
            P := P + 16;
         end loop;
         if P <= AAD'Last then
            Sum := Mix (Sum, AES (Mix (Pad (AAD (P .. AAD'Last)), Mix (Delta_Block, Star))));
         end if;
         return Sum;
      end Header_Hash;

      Delta_Block : Block := Initial_Offset;
      Sum : Block := Zero;
      Value : Block;
      P : Offset := Output'First;
      C : Offset := Input'First;
      Index : Positive := 1;
   begin
      L (0) := Double (Dollar);
      for I in 1 .. L'Last loop
         L (I) := Double (L (I - 1));
      end loop;
      while Last - P >= 15 loop
         Delta_Block := Mix (Delta_Block, Mask (Index));
         Value := Mix (Delta_Block, AES (Mix (Input (C .. C + 15), Delta_Block), Inverse => not Encrypt));
         Output (P .. P + 15) := Value;
         Sum := Mix (Sum, (if Encrypt then Input (C .. C + 15) else Value));
         Index := Index + 1;
         P := P + 16;
         C := C + 16;
      end loop;
      if P <= Last then
         Delta_Block := Mix (Delta_Block, Star);
         Value := AES (Delta_Block);
         for I in 0 .. Last - P loop
            Output (P + I) := Input (C + I) xor Value (1 + I);
         end loop;
         Sum := Mix (Sum, Pad (if Encrypt then Input (C .. Input'Last) else Output (P .. Last)));
      end if;
      Authenticate (Mix (AES (Mix (Sum, Mix (Delta_Block, Dollar))), Header_Hash));
      Wipe (Sum);
      Wipe (Value);
   exception
      when others =>
         Wipe (Sum);
         Wipe (Value);
         raise;
   end Process_OCB;
begin
   if Input'Length /= Output'Length + (if Encrypt then -16 else 16)
     or else Nonce'Length /= Nonce_Size (Mode)
   then
      raise Invalid;
   end if;
   case Mode is
      when 1 => Process_EAX;
      when 2 => Process_OCB;
      when 3 =>
         if (if Encrypt then CryptoLib.Ciphers.Seal_AEAD ("aes256-gcm@openssh.com", K, Nonce, AAD, Input, Output)
             else CryptoLib.Ciphers.Open_AEAD ("aes256-gcm@openssh.com", K, Nonce, AAD, Input, Output))
           /= CryptoLib.Errors.Ok
         then
            raise Invalid;
         end if;
      when others => raise Invalid;
   end case;
exception
   when others =>
      Wipe (Output);
      raise;
end Process_AEAD;
