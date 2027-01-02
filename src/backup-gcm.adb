with CryptoLib.Errors;

package body Backup.GCM is
   use Ada.Streams;
   use Interfaces;
   use type CryptoLib.Errors.Status;

   function Load (Data : Stream_Element_Array; First : Stream_Element_Offset) return Unsigned_64 is
      Result : Unsigned_64 := 0;
   begin
      for I in First .. First + 7 loop
         Result := Shift_Left (Result, 8) or Unsigned_64 (Data (I));
      end loop;
      return Result;
   end Load;

   --  Carry-less multiplication, low 64 bits. The bits of each operand are
   --  spread so that carries fall into the gaps. Integer multiplication takes
   --  the same time for every value, unlike lookup tables.
   function Multiply_Low (X, Y : Unsigned_64) return Unsigned_64 is
      M0 : constant := 16#1111_1111_1111_1111#;
      M1 : constant := 16#2222_2222_2222_2222#;
      M2 : constant := 16#4444_4444_4444_4444#;
      M3 : constant := 16#8888_8888_8888_8888#;
      X0 : constant Unsigned_64 := X and M0;
      X1 : constant Unsigned_64 := X and M1;
      X2 : constant Unsigned_64 := X and M2;
      X3 : constant Unsigned_64 := X and M3;
      Y0 : constant Unsigned_64 := Y and M0;
      Y1 : constant Unsigned_64 := Y and M1;
      Y2 : constant Unsigned_64 := Y and M2;
      Y3 : constant Unsigned_64 := Y and M3;
   begin
      return
        (((X0 * Y0) xor (X1 * Y3) xor (X2 * Y2) xor (X3 * Y1)) and M0)
        or (((X0 * Y1) xor (X1 * Y0) xor (X2 * Y3) xor (X3 * Y2)) and M1)
        or (((X0 * Y2) xor (X1 * Y1) xor (X2 * Y0) xor (X3 * Y3)) and M2)
        or (((X0 * Y3) xor (X1 * Y2) xor (X2 * Y1) xor (X3 * Y0)) and M3);
   end Multiply_Low;

   function Reverse_Bits (Value : Unsigned_64) return Unsigned_64 is
      X : Unsigned_64 := Value;

      procedure Swap (Mask : Unsigned_64; Count : Natural) is
      begin
         X := Shift_Left (X and Mask, Count) or (Shift_Right (X, Count) and Mask);
      end Swap;
   begin
      Swap (16#5555_5555_5555_5555#, 1);
      Swap (16#3333_3333_3333_3333#, 2);
      Swap (16#0F0F_0F0F_0F0F_0F0F#, 4);
      Swap (16#00FF_00FF_00FF_00FF#, 8);
      Swap (16#0000_FFFF_0000_FFFF#, 16);
      return Rotate_Left (X, 32);
   end Reverse_Bits;

   --  Y := (Y xor block) * H in GF(2**128) with the bit order of GCM.
   procedure Absorb (Item : in out Context; High, Low : Unsigned_64) is
      Y1  : constant Unsigned_64 := Item.Y_High xor High;
      Y0  : constant Unsigned_64 := Item.Y_Low xor Low;
      H1  : constant Unsigned_64 := Item.H_High;
      H0  : constant Unsigned_64 := Item.H_Low;
      Y1R : constant Unsigned_64 := Reverse_Bits (Y1);
      Y0R : constant Unsigned_64 := Reverse_Bits (Y0);
      H1R : constant Unsigned_64 := Reverse_Bits (H1);
      H0R : constant Unsigned_64 := Reverse_Bits (H0);

      Z0  : constant Unsigned_64 := Multiply_Low (Y0, H0);
      Z1  : constant Unsigned_64 := Multiply_Low (Y1, H1);
      Z2  : constant Unsigned_64 := Multiply_Low (Y0 xor Y1, H0 xor H1) xor Z0 xor Z1;
      R0  : constant Unsigned_64 := Multiply_Low (Y0R, H0R);
      R1  : constant Unsigned_64 := Multiply_Low (Y1R, H1R);
      R2  : constant Unsigned_64 := Multiply_Low (Y0R xor Y1R, H0R xor H1R) xor R0 xor R1;

      V0  : Unsigned_64 := Z0;
      V1  : Unsigned_64 := Shift_Right (Reverse_Bits (R0), 1) xor Z2;
      V2  : Unsigned_64 := Z1 xor Shift_Right (Reverse_Bits (R2), 1);
      V3  : Unsigned_64 := Shift_Right (Reverse_Bits (R1), 1);
   begin
      V3 := Shift_Left (V3, 1) or Shift_Right (V2, 63);
      V2 := Shift_Left (V2, 1) or Shift_Right (V1, 63);
      V1 := Shift_Left (V1, 1) or Shift_Right (V0, 63);
      V0 := Shift_Left (V0, 1);

      V2 := V2 xor V0 xor Shift_Right (V0, 1) xor Shift_Right (V0, 2) xor Shift_Right (V0, 7);
      V1 := V1 xor Shift_Left (V0, 63) xor Shift_Left (V0, 62) xor Shift_Left (V0, 57);
      V3 := V3 xor V1 xor Shift_Right (V1, 1) xor Shift_Right (V1, 2) xor Shift_Right (V1, 7);
      V2 := V2 xor Shift_Left (V1, 63) xor Shift_Left (V1, 62) xor Shift_Left (V1, 57);
      Item.Y_Low := V2;
      Item.Y_High := V3;
   end Absorb;

   procedure Initialize
     (Item  : out Context;
      Key   : Key_Bytes;
      Nonce : Nonce_Bytes;
      Ok    : out Boolean)
   is
      Zero : constant Tag_Bytes := [others => 0];
      H    : Tag_Bytes;
   begin
      Item.Y_High := 0;
      Item.Y_Low := 0;
      Item.Length := 0;
      Ok := CryptoLib.Ciphers.Initialize
          (Item.Cipher, "aes256-ctr", CryptoLib.Ciphers.Client_To_Server, Key, Zero)
          = CryptoLib.Errors.Ok
        and then CryptoLib.Ciphers.Encrypt (Item.Cipher, Zero, H) = CryptoLib.Errors.Ok
        and then CryptoLib.Ciphers.Initialize
          (Item.Cipher, "aes256-ctr", CryptoLib.Ciphers.Client_To_Server, Key,
           Nonce & Stream_Element_Array'[0, 0, 0, 1]) = CryptoLib.Errors.Ok
        and then CryptoLib.Ciphers.Encrypt (Item.Cipher, Zero, Item.Mask) = CryptoLib.Errors.Ok;
      if Ok then
         Item.H_High := Load (H, 1);
         Item.H_Low := Load (H, 9);
      end if;
   end Initialize;

   procedure Apply
     (Item : in out Context;
      Data : in out Stream_Element_Array;
      Ok   : out Boolean)
   is
      Result : Stream_Element_Array (Data'Range);
   begin
      if Data'Length = 0 then
         Ok := True;
         return;
      end if;
      Ok := CryptoLib.Ciphers.Encrypt (Item.Cipher, Data, Result) = CryptoLib.Errors.Ok;
      Data := Result;
   end Apply;

   procedure Authenticate
     (Item       : in out Context;
      Ciphertext : Stream_Element_Array)
   is
      Pos   : Stream_Element_Offset := Ciphertext'First;
      Block : Tag_Bytes := [others => 0];
      Left  : Stream_Element_Offset;
   begin
      while Pos + 15 <= Ciphertext'Last loop
         Absorb (Item, Load (Ciphertext, Pos), Load (Ciphertext, Pos + 8));
         Pos := Pos + 16;
      end loop;
      Left := Ciphertext'Last - Pos + 1;
      if Left > 0 then
         Block (1 .. Left) := Ciphertext (Pos .. Ciphertext'Last);
         Absorb (Item, Load (Block, 1), Load (Block, 9));
      end if;
      Item.Length := Item.Length + Ciphertext'Length;
   end Authenticate;

   function Tag (Item : Context) return Tag_Bytes is
      Final  : Context;
      Result : Tag_Bytes;
   begin
      Final.H_High := Item.H_High;
      Final.H_Low := Item.H_Low;
      Final.Y_High := Item.Y_High;
      Final.Y_Low := Item.Y_Low;
      Absorb (Final, 0, Item.Length * 8);
      for I in 0 .. 7 loop
         Result (Stream_Element_Offset (I + 1)) :=
           Stream_Element (Shift_Right (Final.Y_High, 56 - 8 * I) and 16#FF#);
         Result (Stream_Element_Offset (I + 9)) :=
           Stream_Element (Shift_Right (Final.Y_Low, 56 - 8 * I) and 16#FF#);
      end loop;
      for I in Result'Range loop
         Result (I) := Result (I) xor Item.Mask (I);
      end loop;
      return Result;
   end Tag;
end Backup.GCM;
