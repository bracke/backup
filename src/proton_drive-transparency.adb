with Ada.Characters.Handling;
with Interfaces.C;
with Proton_Drive.Runtime;
with System;

package body Proton_Drive.Transparency is
   package J renames Jsonlib.Documents;
   subtype Block is String (1 .. 32);
   Zero : constant Block := [others => ASCII.NUL];

   function Canonical (Email : String) return String is
      Result : String (1 .. Email'Length);
      Last : Natural := 0;
      Local : Boolean := True;
      Plus : Boolean := False;
   begin
      for C of Email loop
         if C = '@' then
            Local := False;
         elsif C = '+' then
            Plus := True;
         end if;
         if not Local or else (not Plus and then C not in '.' | '-' | '_') then
            Last := Last + 1;
            Result (Last) := Ada.Characters.Handling.To_Lower (C);
         end if;
      end loop;
      return Result (1 .. Last);
   end Canonical;

   function Decode (Hex : String; Size : Positive) return String is
      function Digit (C : Character) return Natural is
        (case C is
            when '0' .. '9' => Character'Pos (C) - 48,
            when 'a' .. 'f' => Character'Pos (C) - 87,
            when 'A' .. 'F' => Character'Pos (C) - 55,
            when others => raise Constraint_Error);
      Result : String (1 .. Size);
      P : Positive := Hex'First;
   begin
      if Hex'Length /= Size * 2 then
         raise Constraint_Error;
      end if;
      for C of Result loop
         C := Character'Val (16 * Digit (Hex (P)) + Digit (Hex (P + 1)));
         P := P + 2;
      end loop;
      return Result;
   end Decode;

   function Compute (Identifier, Proof, Key : String) return String is
      use System;
      subtype Int is Interfaces.C.int;
      use type Int;
      function Sym (Name : String) return Address is (Runtime.Symbol (Runtime.Sodium, "crypto_" & Name));
      function Valid (P : Address) return Int
        with Import, Convention => C, Address => Sym ("core_ed25519_is_valid_point");
      function Add (R, A, B : Address) return Int
        with Import, Convention => C, Address => Sym ("core_ed25519_add");
      function Sub (R, A, B : Address) return Int
        with Import, Convention => C, Address => Sym ("core_ed25519_sub");
      function Mul (R, N, P : Address) return Int
        with Import, Convention => C, Address => Sym ("scalarmult_ed25519_noclamp");
      function Base (R, N : Address) return Int
        with Import, Convention => C, Address => Sym ("scalarmult_ed25519_base_noclamp");
      procedure Reduce (R, N : Address)
        with Import, Convention => C, Address => Sym ("core_ed25519_scalar_reduce");
      function Digest (S : String) return String is
        (From_Bytes (Ada.Streams.Stream_Element_Array (CryptoLib.Hashes.SHA512 (To_Bytes (S)))));
      function Times_Eight (P : Block; R : out Block) return Boolean is
         A, B : Block;
      begin
         return Add (A'Address, P'Address, P'Address) = 0 and then Add (B'Address, A'Address, A'Address) = 0
           and then Add (R'Address, B'Address, B'Address) = 0;
      end Times_Eight;
   begin
      declare
         Y : constant Block := Decode (Key, 32);
         Pi : constant String := Decode (Proof, 80);
         Gamma : constant Block := Pi (1 .. 32);
         C : constant Block := Pi (33 .. 48) & Zero (1 .. 16);
         S : constant Block := Pi (49 .. 80);
         Wide : constant String := S & Zero;
         H, U, V, A, B : Block;
         Found : Boolean := False;
      begin
         Reduce (A'Address, Wide'Address);
         if A /= S or else Valid (Y'Address) /= 1 or else Valid (Gamma'Address) /= 1 then
            return "";
         end if;
         for I in 0 .. 255 loop
            if Times_Eight (Digest (ASCII.ETX & ASCII.SOH & Y & Identifier & Character'Val (I)
                                    & ASCII.NUL) (1 .. 32), H)
            then
               Found := True;
               exit;
            end if;
         end loop;
         if not Found or else Base (A'Address, S'Address) /= 0 or else Mul (B'Address, C'Address, Y'Address) /= 0
           or else Sub (U'Address, A'Address, B'Address) /= 0 or else Mul (A'Address, S'Address, H'Address) /= 0
           or else Mul (B'Address, C'Address, Gamma'Address) /= 0 or else Sub (V'Address, A'Address, B'Address) /= 0
           or else Digest (ASCII.ETX & ASCII.STX & H & Gamma & U & V & ASCII.NUL) (1 .. 16) /= C (1 .. 16)
           or else not Times_Eight (Gamma, A)
         then
            return "";
         end if;
         return Hex_Text (Digest (ASCII.ETX & ASCII.ETX & A & ASCII.NUL));
      end;
   exception
      when Constraint_Error => return "";
   end Compute;

   function Verify_VRF (Identifier, Proof : String; Key : String := Production_Key) return String is
   begin
      return Compute (Identifier, Proof, Key);
   exception
      when Runtime.Unavailable => return "";
   end Verify_VRF;

   function Verify_Path
     (Doc : J.Document; Neighbors : J.Node; Tree_Hash, VRF_Hash, Data : String;
      Revision, Min_Epoch : Positive; Absent : Boolean) return Boolean
   is
      use type J.Value_Kind;
      function Hash (Value : String) return Block is
        (From_Bytes (Ada.Streams.Stream_Element_Array (SHA256_Of (Value))));
      function Word (N : Natural) return String is
        ([for I in 1 .. 4 => Character'Val ((N / 256 ** (4 - I)) mod 256)]);
      Value : Block := Zero;
      Path : Block;
      Started : Boolean := not Absent;
   begin
      if Doc.Kind (Neighbors) /= J.Array_Value or else Doc.Length (Neighbors) /= 256 then
         return False;
      end if;
      Path := Decode (VRF_Hash, 64) (1 .. 28) & Word (Revision);
      if not Absent then
         Value := Hash (Hash (Data) & Word (Min_Epoch));
      end if;
      for I in reverse 0 .. 255 loop
         declare
            Node : constant J.Node := Doc.Element (Neighbors, I + 1);
            Other : Block := Zero;
            Left : constant Boolean := (Character'Pos (Path (1 + I / 8)) / 2 ** (7 - I mod 8)) mod 2 = 1;
         begin
            if Doc.Kind (Node) /= J.Null_Value then
               if Doc.Kind (Node) /= J.String_Value then
                  return False;
               end if;
               Other := Decode (Doc.As_String (Node), 32);
               Started := True;
            end if;
            if Started then
               Value := Hash (if Left then Other & Value else Value & Other);
            end if;
         end;
      end loop;
      return Started and then Value = Decode (Tree_Hash, 32);
   exception
      when Constraint_Error => return False;
   end Verify_Path;
end Proton_Drive.Transparency;
