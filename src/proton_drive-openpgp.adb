with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with Zlib;
with CryptoLib.Argon2;
with CryptoLib.Ciphers;
with CryptoLib.Constant_Time;
with CryptoLib.Curve25519;
with CryptoLib.Ed25519;
with CryptoLib.Errors;
with CryptoLib.Hashes;
with CryptoLib.HKDF;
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
      Item.Verification_Only := False;
      Item.Is_V6 := False;
      Item.Modern := (others => <>);
   end Clear;

   procedure Copy_Verifier (Source : Key; Target : out Key) is
   begin
      Clear (Target);
      if not Source.Ready then
         raise Invalid;
      end if;
      Target.Public := Source.Public;
      Target.Primary_ID := Source.Primary_ID;
      Target.Modern := Source.Modern;
      Target.Is_V6 := Source.Is_V6;
      Target.Verification_Only := True;
   end Copy_Verifier;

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

   Context_Name : constant String := "context@proton.ch";
   Key_List_Context : constant String := "key-transparency.key-list";
   Inviter_Context : constant String := "drive.share-member.inviter";
   Member_Context : constant String := "drive.share-member.member";

   function Epoch_Seconds return Offset is
      use Ada.Calendar;
   begin
      return Offset ((Clock - Formatting.Time_Of (1970, 1, 1)) - 0.5);
   end Epoch_Seconds;

   function U32 (Data : Octets; I : Offset) return Offset is
     (Offset (Data (I)) * 16#1000000# + Offset (Data (I + 1)) * 16#10000#
      + Offset (Data (I + 2)) * 256 + Offset (Data (I + 3)));

   function Verify_Signature
     (Signer, Data, Wire : Octets; Kind : Byte; Context : String; Key_Created : Offset := -1;
      Signed_At : access Long_Long_Integer := null; Issuer : Octets := [1 .. 0 => 0];
      Earliest : Offset := -1; Modes : access Preferences := null) return Boolean
   is
      V6 : constant Boolean := Issuer'Length = 32;
      Packet : constant Octets (1 .. Wire'Length) := Wire;
      Start : constant Offset := (if Packet (2) < 192 then 3 else 4);
      Size : constant Offset := (if Start = 3 then Offset (Packet (2))
                                 else (Offset (Packet (2)) - 192) * 256 + Offset (Packet (3)) + 192);
      function U16 (Pos : Offset) return Offset is
        (Offset (Packet (Pos)) * 256 + Offset (Packet (Pos + 1)));
      Fields : constant Offset := Start + (if V6 then 8 else 6);
      Last : constant Offset := Fields - 1 + (if V6 then U32 (Packet, Start + 4) else U16 (Start + 4));
      Count : constant Offset := Last - Start + 1;
      Pos : Offset := Last + (if V6 then 5 + U32 (Packet, Last + 1) else 3 + U16 (Last + 1));
      Sig : Octets (1 .. 64) := [others => 0];
      Created : Offset := -1;
      Choices : Preferences;
      Have_Preferences, Have_Features, Have_Compression : Boolean := False;
      Allows_V2 : Boolean := True;
      function Valid_Fields return Boolean is
         Certificate : constant Boolean := Key_Created >= 0;
         Key_Life, Signature_Life : Offset := -1;
         Have_Flags : Boolean := False;
         I : Offset := Fields;
         Have_Issuer : Boolean := False;
         Found : Boolean := False;
      begin
         while I <= Last loop
            declare
               N : constant Offset := Offset (Packet (I));
            begin
               if N not in 1 .. 191 or else I + N > Last then
                  return False;
               end if;
               if (Certificate or else V6 or else Context = Key_List_Context)
                 and then Packet (I + 1) mod 128 in 2 | 3 | 9
               then
                  if N /= 5 then
                     return False;
                  end if;
                  case Packet (I + 1) mod 128 is
                     when 2 =>
                        if Created >= 0 then
                           return False;
                        end if;
                        Created := U32 (Packet, I + 2);
                     when 3 =>
                        if Signature_Life >= 0 then
                           return False;
                        end if;
                        Signature_Life := U32 (Packet, I + 2);
                     when others =>
                        if Key_Life >= 0 then
                           return False;
                        end if;
                        Key_Life := U32 (Packet, I + 2);
                  end case;
               elsif Packet (I + 1) mod 128 = 22
                 and then ((V6 and then Kind = 31) or else (not V6 and then Kind in 16 .. 19))
               then
                  if Have_Compression then
                     return False;
                  end if;
                  Have_Compression := True;
                  --  A zero ahead of a supported compressor explicitly prefers literal packets.
                  for J in I + 2 .. I + N loop
                     if Packet (J) <= 3 then
                        Choices.Compression := Packet (J);
                        exit;
                     end if;
                  end loop;
               elsif V6 and then Kind = 31 and then Packet (I + 1) mod 128 = 30 then
                  if N < 2 or else Have_Features then
                     return False;
                  end if;
                  Have_Features := True;
                  Allows_V2 := (Packet (I + 2) and 8) /= 0;
               elsif V6 and then Kind = 31 and then Packet (I + 1) mod 128 = 39 then
                  if N mod 2 = 0 or else Have_Preferences then
                     return False;
                  end if;
                  Have_Preferences := True;
                  for J in 1 .. (N - 1) / 2 loop
                     declare
                        M : constant Byte := Packet (I + 2 * J + 1);
                     begin
                        if Packet (I + 2 * J) = 9 and then M in Mode_Set'Range then
                           Choices.Supported (M) := True;
                           if Choices.Preferred = 0 then
                              Choices.Preferred := M;
                           end if;
                        end if;
                     end;
                  end loop;
               elsif V6 and then Packet (I + 1) mod 128 = 33 then
                  if Have_Issuer or else N /= 34 or else Packet (I + 2) /= 6
                    or else Packet (I + 3 .. I + N) /= Issuer
                  then
                     return False;
                  end if;
                  Have_Issuer := True;
               elsif Certificate and then Packet (I + 1) mod 128 = 27 then
                  if Have_Flags or else N < 2
                    or else (Packet (I + 2) and (if Kind = 24 then 12 else 2)) = 0
                  then
                     return False;
                  end if;
                  Have_Flags := True;
               elsif Packet (I + 1) mod 128 = 20 then
                  if N < 9 or else 9 + U16 (I + 6) + U16 (I + 8) /= N then
                     return False;
                  end if;
                  if Packet (I + 10 .. I + 9 + U16 (I + 6)) = To_Bytes (Context_Name) then
                     if Found or else Context = "" or else Packet (I + 2 .. I + 5) /= [128, 0, 0, 0]
                       or else Packet (I + 10 + U16 (I + 6) .. I + N) /= To_Bytes (Context)
                     then
                        return False;
                     end if;
                     Found := True;
                  elsif Packet (I + 1) >= 128 then
                     return False;
                  end if;
               elsif Packet (I + 1) >= 128 and then Packet (I + 1) mod 128 not in 2 | 16 | 33 then
                  return False;
               end if;
               I := I + N + 1;
            end;
         end loop;
         if V6 and then not Have_Issuer then
            return False;
         end if;
         if Certificate or else V6 or else Context = Key_List_Context then
            declare
               Now : constant Offset := Epoch_Seconds;
            begin
               --  Key lifetimes start at key creation, signature lifetimes at signing.
               if Created < 0 or else Created < Key_Created or else Created < Earliest
                 or else Created > Now + 300
                 or else (Key_Life > 0 and then Now - Key_Created >= Key_Life)
                 or else (Signature_Life > 0 and then Now - Created >= Signature_Life)
               then
                  return False;
               end if;
            end;
         end if;
         --  Older key lists lack the context. A different signed context always fails.
         return Context = Key_List_Context or else Found = (Context /= "");
      end Valid_Fields;

      function Digest return Octets is
         Trailer : constant Octets :=
           Packet (Start .. Last) & [Packet (Start), 255, 0, 0, Byte (Count / 256), Byte (Count mod 256)];
         SHA256 : Hash.SHA256_Context;
         SHA512 : Hash.SHA512_Context;
      begin
         case Packet (Start + 3) is
            when 8 =>
               Hash.Initialize_SHA256 (SHA256);
               Hash.Update (SHA256, Data);
               Hash.Update (SHA256, Trailer);
               return Octets (Hash.Finalize (SHA256));
            when 10 =>
               Hash.Initialize_SHA512 (SHA512);
               if V6 then
                  Hash.Update (SHA512, Packet (Pos + 3 .. Pos + 34));
               end if;
               Hash.Update (SHA512, Data);
               Hash.Update (SHA512, Trailer);
               return Octets (Hash.Finalize (SHA512));
            when others => raise Invalid;
         end case;
      end Digest;
   begin
      if Packet (1) /= 16#C2# or else Packet (2) >= 224 or else Size + Start - 1 /= Packet'Length
        or else (if V6 then Packet (Start .. Start + 3) /= [6, Kind, 27, 10]
                   or else Pos + 98 /= Packet'Last or else Packet (Pos + 2) /= 32
                 else Packet (Start .. Start + 2) /= [4, Kind, 22])
        or else ((Kind in 0 .. 1 or else Key_Created >= 0) and then not Valid_Fields)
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
         if V6 then
            Pos := Pos + 33;
            Sig := Packet (Pos .. Pos + 63);
            Pos := Pos + 64;
         else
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
         end if;
         if Pos /= Packet'Last + 1 or else CryptoLib.Ed25519.Verify (Signer, Sig, Hash) /= CryptoLib.Errors.Ok then
            return False;
         end if;
         if Modes /= null then
            Modes.all := (if Allows_V2 then Choices else (Compression => Choices.Compression, others => <>));
         end if;
         if Signed_At /= null then
            Signed_At.all := Long_Long_Integer (Created);
         end if;
         return True;
      end;
   end Verify_Signature;

   function Verify_V4
     (Signer, Data, Wire : Octets; Kind : Byte; Context : String; Key_Created : Offset := -1) return Boolean is
     (Verify_Signature (Signer, Data, Wire, Kind, Context, Key_Created));

   function Verify_Packet (Signer, Data, Packet : Octets; Kind : Byte) return Boolean is
     (Verify_V4 (Signer, Data, Packet, Kind, ""));

   function Verify_With_Key (Item : Key; Data, Wire : Octets; Kind : Byte; Context : String := "") return Boolean is
     (if Item.Is_V6 then
         Verify_Signature (Item.Modern.Public, Data, Wire, Kind, Context,
                           Issuer => Item.Modern.Fingerprint, Earliest => Item.Modern.Created)
      else Verify_V4 (Item.Public, Data, Wire, Kind, Context));

   function Verify (Item : Key; Text, Signature : String) return Boolean is
   begin
      if not Item.Ready and then not Item.Verification_Only then
         return False;
      end if;
      declare
         Packet : constant Octets := Dearmor (Signature, "SIGNATURE");
         Value : constant Octets (1 .. Text'Length) with Import, Address => Text'Address;
         Kind : constant Byte := Packet (if Packet (2) < 192 then 4 else 5);
      begin
         return Kind in 0 .. 1 and then Verify_With_Key (Item, Value, Packet, Kind);
      end;
   exception
      when Invalid | Constraint_Error => return False;
   end Verify;

   procedure Read_Length (Data : Octets; Pos : in out Offset; Size : out Offset; Partial : out Boolean) is
   begin
      Size := Offset (Data (Pos));
      Pos := Pos + 1;
      Partial := Size in 224 .. 254;
      if Size in 192 .. 223 then
         Size := (Size - 192) * 256 + Offset (Data (Pos)) + 192;
         Pos := Pos + 1;
      elsif Size = 255 then
         Size := 0;
         for I in 1 .. 4 loop
            Size := Size * 256 + Offset (Data (Pos));
            Pos := Pos + 1;
         end loop;
      elsif Partial then
         Size := 2 ** Natural (Size - 224);
      end if;
      if Size > Data'Last - Pos + 1 then
         raise Invalid;
      end if;
   end Read_Length;

   procedure Next (Data : Octets; Pos : in out Offset; Tag : out Byte; First, Last : out Offset) is
      Size : Offset;
      Partial : Boolean;
   begin
      if Data (Pos) < 192 then
         raise Invalid;
      end if;
      Tag := Data (Pos) mod 64;
      Pos := Pos + 1;
      Read_Length (Data, Pos, Size, Partial);
      if Partial or else (Size = 0 and then Tag /= 21) then
         raise Invalid;
      end if;
      First := Pos;
      Last := Pos + Size - 1;
      Pos := Last + 1;
   end Next;

   --  RFC 9580 section 4.2.1.4. Compact the fragments in the existing buffer,
   --  preserving any following signature or padding. Never allocate from a
   --  declared fragment length. A definite final length, even zero, is required.
   procedure Next_Data
     (Data : in out Octets; Limit, Pos : in out Offset; Tag : out Byte; First, Last : out Offset)
   is
      Size, Dest : Offset;
      Partial : Boolean;
   begin
      if Pos >= Limit or else Data (Pos + 1) not in 224 .. 254 then
         Next (Data (Data'First .. Limit), Pos, Tag, First, Last);
         return;
      end if;
      if Data (Pos) not in 200 | 203 | 210 or else Data (Pos + 1) < 233 then
         raise Invalid;
      end if;
      Tag := Data (Pos) mod 64;
      Pos := Pos + 1;
      First := Pos + 1;
      Dest := First;
      loop
         Read_Length (Data (Data'First .. Limit), Pos, Size, Partial);
         if Dest /= Pos and then Size > 0 then
            Data (Dest .. Dest + Size - 1) := Data (Pos .. Pos + Size - 1);
         end if;
         Dest := Dest + Size;
         Pos := Pos + Size;
         exit when not Partial;
      end loop;
      if Pos <= Limit then
         Data (Dest .. Dest + Limit - Pos) := Data (Pos .. Limit);
      end if;
      Limit := Limit - (Pos - Dest);
      Pos := Dest;
      Last := Dest - 1;
   end Next_Data;

   --  Accept exactly one trailing Padding packet at the outer message level.
   procedure Check_Tail (Data : Octets; Last : Offset; Allow_Padding : Boolean) is
      Pos : Offset := Last + 1;
      Tag : Byte;
      Start, Finish : Offset;
   begin
      if Last /= Data'Last then
         if not Allow_Padding then
            raise Invalid;
         end if;
         Next (Data, Pos, Tag, Start, Finish);
         if Tag /= 21 or else Finish /= Data'Last then
            raise Invalid;
         end if;
      end if;
   end Check_Tail;

   function Valid_Email (Email : String) return Boolean is
     (Email'Length in 3 .. 254 and then Ada.Strings.Fixed.Count (Email, "@") = 1
      and then Email (Email'First) /= '@' and then Email (Email'Last) /= '@'
      and then (for all C of Email => C > ' ' and then C not in ASCII.DEL | '<' | '>'));

   --  A pinned certificate must bind the supplied mailbox to its primary.
   --  Accept a bare mailbox or the final <mailbox> of a display name.
   function Matches (Identity, Email : String) return Boolean is
      Start : constant Integer := Identity'Last - Email'Length - 1;
   begin
      return Identity = Email or else Identity = Email & " <" & Email & ">" or else
        (Start >= Identity'First and then Identity (Start .. Identity'Last) = "<" & Email & ">"
         and then (Start = Identity'First or else Identity (Start - 1) = ' ')
         and then (for all C of Identity (Identity'First .. Start - 1) => C not in '<' | '>' | '@' and then C >= ' '));
   end Matches;

   procedure Read_Certificate
     (Armor, Email : String; Item : out Key; Subkey : out Octets; Info : out Certificate_Info)
   is
      Data : constant Octets := Dearmor (Armor, "PUBLIC KEY BLOCK");
      Tag : Byte;
      First, Last, Pos : Offset := 1;
      P : Octets (1 .. 54);
      Certified, Has_Subkey : Boolean := False;

      procedure Check (Signed : Octets; Created : Offset; Binding : Boolean) is
         Start : constant Offset := Pos;
         Kind : Byte;
      begin
         Next (Data, Pos, Tag, First, Last);
         if Tag /= 2 or else First = Last then
            raise Invalid;
         end if;
         Kind := Data (First + 1);
         if (if Binding then Kind /= 24 else Kind not in 16 .. 19)
           or else not Verify_V4 (Item.Public, Signed, Data (Start .. Last), Kind, "", Created)
         then
            raise Invalid;
         end if;
      end Check;
   begin
      Clear (Item);
      Subkey := [others => 0];
      Info := (others => <>);
      if not Valid_Email (Email) then
         raise Invalid;
      end if;
      Next (Data, Pos, Tag, First, Last);
      if Tag /= 6 or else Last - First /= 50 or else Data (First) /= 4
        or else Data (First + 5 .. First + 18) /= [22] & Ed_OID & [1, 7, 64]
      then
         raise Invalid;
      end if;
      Item.Public := Data (First + 19 .. Last);
      P := [153, 0, 51] & Data (First .. Last);
      while Pos <= Data'Last loop
         Next (Data, Pos, Tag, First, Last);
         if Tag = 13 and then not Has_Subkey then
            declare
               UID : constant Octets := Data (First .. Last);
               Size : constant Offset := UID'Length;
            begin
               Check (P & [180, 0, 0, Byte (Size / 256), Byte (Size mod 256)] & UID, U32 (P, 5), False);
               Certified := Certified or else Matches (From_Bytes (UID), Email);
            end;
         elsif Tag = 14 and then Certified and then not Has_Subkey then
            if Last - First /= 55 or else Data (First) /= 4
              or else Data (First + 5 .. First + 19) /= [18] & DH_OID & [1, 7, 64]
              or else Data (First + 52 .. Last) /= [3, 1, 8, 7]
            then
               raise Invalid;
            end if;
            Subkey := Data (First .. Last);
            Check (P & [153, 0, 56] & Subkey, U32 (Subkey, 2), True);
            Has_Subkey := True;
         else
            --  Refuse revocations, extra signatures, keyrings and unknown packets.
            raise Invalid;
         end if;
      end loop;
      if not Certified then
         raise Invalid;
      end if;
      Item.Fingerprint := Octets (Hash.SHA1 (P));
      Info.Fingerprint := To_Unbounded_String (Hex_Text (From_Bytes (Item.Fingerprint)));
      Info.Primary_Hash := To_Unbounded_String (SHA256_Hex (From_Bytes (P)));
      if Has_Subkey then
         Info.Subkey_Hash := To_Unbounded_String (SHA256_Hex (From_Bytes ([153, 0, 56] & Subkey)));
      end if;
      Item.Verification_Only := True;
   end Read_Certificate;

   function Check_Certificate (Armor, Email : String; Can_Invite : out Boolean) return String is
      Item : Key;
      Info : constant Certificate_Info := Inspect_Certificate (Armor, Email, Item);
   begin
      Can_Invite := Length (Info.Subkey_Hash) > 0;
      if Length (Info.Fingerprint) = 0 then
         declare
            Modern : Companion_Key;
            Verified : constant Certificate_Info := Inspect_Companion (Armor, Email, Modern);
         begin
            Can_Invite := Length (Verified.Subkey_Hash) > 0;
            return To_String (Verified.Fingerprint);
         end;
      end if;
      return To_String (Info.Fingerprint);
   end Check_Certificate;

   function Inspect_Certificate (Armor, Email : String; Signer : out Key) return Certificate_Info is
      Subkey : Octets (1 .. 56);
      Info : Certificate_Info;
   begin
      Read_Certificate (Armor, Email, Signer, Subkey, Info);
      return Info;
   exception
      when Invalid | Constraint_Error =>
         Clear (Signer);
         return (others => <>);
   end Inspect_Certificate;

   procedure Extract_V6 (Packet : Octets; Password : String; Material : out Secret);

   function Read_V6
     (Data : Octets; Email, Password : String; Signer : out Companion_Key;
      Seed, Scalar : out Secret) return Certificate_Info
   is
      Private_Key : constant Boolean := Password /= "";
      Info : Certificate_Info;
      Primary : Octets (1 .. 47);
      Certified : Boolean := False;
   begin
      declare
         Pos : Offset := 1;
         First, Last : Offset;
         Tag : Byte;

         procedure Read_Key (Expected_Tag, Algorithm : Byte; Digest : out Unbounded_String) is
         begin
            Next (Data, Pos, Tag, First, Last);
            if Tag /= (if not Private_Key then Expected_Tag elsif Expected_Tag = 6 then 5 else 7)
              or else (if Private_Key then Last - First not in 117 | 120 | 121 | 124 | 126 | 129 | 130
                       else Last - First /= 41)
              or else Data (First) /= 6
              or else Data (First + 5) /= Algorithm or else U32 (Data, First + 6) /= 32
            then
               raise Invalid;
            end if;
            if Private_Key then
               if Expected_Tag = 6 then
                  Extract_V6 (Data (First .. Last), Password, Seed);
               else
                  Extract_V6 (Data (First .. Last), Password, Scalar);
               end if;
               Last := First + 41;
            end if;
            Digest := To_Unbounded_String
              (SHA256_Hex (From_Bytes ([16#9B#, 0, 0, 0, 42] & Data (First .. Last))));
         end Read_Key;

         procedure Read_Signature (Kind, Max_Kind : Byte; Signed : Octets; Created : Offset) is
            Start : constant Offset := Pos;
            Modes : aliased Preferences;
         begin
            Next (Data, Pos, Tag, First, Last);
            if Tag /= 2 or else First = Last or else Data (First + 1) not in Kind .. Max_Kind
              or else not Verify_Signature
                (Signer.Public, Signed, Data (Start .. Last), Data (First + 1), "", Created,
                 Issuer => Signer.Fingerprint, Modes => Modes'Access)
            then
               raise Invalid;
            end if;
            if Kind = 31 then
               Signer.Modes := Modes;
            end if;
         end Read_Signature;
      begin
         Seed := [others => 0];
         Scalar := [others => 0];
         Signer := (others => <>);
         Read_Key (6, 27, Info.Primary_Hash);
         Info.Fingerprint := Info.Primary_Hash;
         Primary := [16#9B#, 0, 0, 0, 42] & Data (First .. Last);
         Signer.Public := Data (First + 10 .. Last);
         Signer.Fingerprint := Octets (Hash.SHA256 (Primary));
         Signer.Created := U32 (Data, First + 1);
         Read_Signature (31, 31, Primary, Signer.Created);
         while Pos <= Data'Last and then Data (Pos) = 16#CD# loop
            Next (Data, Pos, Tag, First, Last);
            declare
               UID : constant Octets := Data (First .. Last);
               Size : constant Offset := UID'Length;
            begin
               Read_Signature (16, 19, Primary & [180, 0, 0, Byte (Size / 256), Byte (Size mod 256)] & UID,
                               Signer.Created);
               Certified := Certified or else Matches (From_Bytes (UID), Email);
            end;
         end loop;
         if not Private_Key and then (not Certified or else not Valid_Email (Email)) then
            raise Invalid;
         end if;
         if Pos <= Data'Last and then Data (Pos) /= 213 then
            Read_Key (14, 25, Info.Subkey_Hash);
            Signer.Encryption_Key := Data (First + 10 .. Last);
            Signer.Subkey_Fingerprint := Octets (Hash.SHA256 ([16#9B#, 0, 0, 0, 42] & Data (First .. Last)));
            Read_Signature (24, 24, Primary & [16#9B#, 0, 0, 0, 42] & Data (First .. Last),
                            U32 (Data, First + 1));
         end if;
         Check_Tail (Data, Pos - 1, not Private_Key);
         if Private_Key and then Length (Info.Subkey_Hash) = 0 then
            raise Invalid;
         end if;
         return Info;
      end;
   end Read_V6;

   function Inspect_Companion (Armor, Email : String; Signer : out Companion_Key) return Certificate_Info is
      Seed, Scalar : Secret;
   begin
      return Read_V6 (Dearmor (Armor, "PUBLIC KEY BLOCK"), Email, "", Signer, Seed, Scalar);
   exception
      when Invalid | Constraint_Error =>
         Signer := (others => <>);
         return (others => <>);
   end Inspect_Companion;

   function Valid_List_Data (Data : String) return Boolean is
     (Data'Length in 1 .. 65_536 and then (for all C of Data => C not in ASCII.CR | ASCII.LF));

   function Verify_V6_List_Packet
     (Signers : Companion_Keys; Data : String; Packet : Octets; Kind : Byte;
      Signed_At : access Long_Long_Integer := null) return Boolean is
     (for some Key of Signers =>
        Verify_Signature (Key.Public, To_Bytes (Data), Packet, Kind, Key_List_Context,
                          Signed_At => Signed_At, Issuer => Key.Fingerprint, Earliest => Key.Created));

   function Verify_V6_Key_List
     (Signers : Companion_Keys; Data, Signature : String; Signed_At : out Long_Long_Integer) return Boolean
   is
      Created : aliased Long_Long_Integer := -1;
   begin
      Signed_At := -1;
      if not Valid_List_Data (Data) then
         return False;
      end if;
      declare
         Packet : constant Octets := Dearmor (Signature, "SIGNATURE");
         Pos : Offset := 1;
         First, Last : Offset;
         Tag : Byte;
      begin
         Next (Packet, Pos, Tag, First, Last);
         if Tag /= 2 or else Last /= Packet'Last or else First = Last or else Packet (First + 1) not in 0 .. 1
           or else not Verify_V6_List_Packet (Signers, Data, Packet, Packet (First + 1), Created'Access)
         then
            return False;
         end if;
         Signed_At := Created;
         return True;
      end;
   exception
      when Invalid | Constraint_Error => return False;
   end Verify_V6_Key_List;

   function Verify_Key_List
     (Signer : Key; Data, Signature : String; Signed_At : access Long_Long_Integer := null;
      Companions : Companion_Keys := []; Require_V6 : Boolean := False) return Boolean is
   begin
      if Signed_At /= null then
         Signed_At.all := -1;
      end if;
      if not Signer.Verification_Only or else Signer.Is_V6 or else not Valid_List_Data (Data) then
         return False;
      end if;
      declare
         Packet : constant Octets := Dearmor (Signature, "SIGNATURE");
         Pos : Offset := 1;
         First, Last, Start : Offset;
         V4_Start, V4_End : Offset := 0;
         Tag, Kind : Byte;
         Have_V6 : Boolean := False;
      begin
         while Pos <= Packet'Last loop
            Start := Pos;
            Next (Packet, Pos, Tag, First, Last);
            if Tag /= 2 or else First = Last or else Packet (First + 1) not in 0 .. 1 then
               return False;
            elsif Packet (First) = 4 and then V4_Start = 0 then
               V4_Start := Start;
               V4_End := Last;
               Kind := Packet (First + 1);
            elsif not Have_V6 and then Packet (First) = 6 then
               Have_V6 := Verify_V6_List_Packet (Companions, Data, Packet (Start .. Last), Packet (First + 1));
               if not Have_V6 then
                  return False;
               end if;
            else
               return False;
            end if;
         end loop;
         return V4_Start > 0 and then (Have_V6 or else not Require_V6) and then Verify_Signature
           (Signer.Public, To_Bytes (Data), Packet (V4_Start .. V4_End), Kind, Key_List_Context,
            Signed_At => Signed_At);
      end;
   exception
      when Invalid | Constraint_Error => return False;
   end Verify_Key_List;

   function Import_Signer (Armor, Email : String; Item : out Key) return Boolean is
      Info : constant Certificate_Info := Inspect_Certificate (Armor, Email, Item);
   begin
      if Length (Info.Fingerprint) > 0 then
         return True;
      end if;
      if Length (Inspect_Companion (Armor, Email, Item.Modern).Fingerprint) = 0 then
         return False;
      end if;
      Item.Is_V6 := True;
      Item.Verification_Only := True;
      return True;
   end Import_Signer;

   procedure Recipient_Key
     (Armor, Email : String; Target : out Curve.Public_Key; Fingerprint : out Secret; Size : out Offset;
      Modes : out Preferences)
   is
      Primary : Key;
      S : Octets (1 .. 56);
      Info : Certificate_Info;
   begin
      Fingerprint := [others => 0];
      Modes := (others => <>);
      begin
         Read_Certificate (Armor, Email, Primary, S, Info);
      exception
         when Invalid | Constraint_Error =>
            declare
               Modern : Companion_Key;
            begin
               Info := Inspect_Companion (Armor, Email, Modern);
               if Length (Info.Subkey_Hash) = 0 then
                  raise Invalid;
               end if;
               Target := Curve.Public_Key (Modern.Encryption_Key);
               Fingerprint := Modern.Subkey_Fingerprint;
               Size := 32;
               Modes := Modern.Modes;
               return;
            end;
      end;
      if Length (Info.Subkey_Hash) = 0 then
         raise Invalid;
      end if;
      Target := Curve.Public_Key (S (21 .. 52));
      Fingerprint (1 .. 20) := Octets (Hash.SHA1 ([153, 0, 56] & S));
      Size := 20;
   end Recipient_Key;

   function AES_Size (Algorithm : Byte) return Offset is
     (case Algorithm is
         when 7 => 16, when 8 => 24, when 9 => 32, when others => raise Invalid);

   procedure Apply_CFB (K, IV : Octets; Data : in out Octets; Encrypt : Boolean := False) is
      package AES renames CryptoLib.Ciphers;
      Context : AES.Cipher_State;
      Feedback : Block := IV;
      Mask : Block := Zero;
      J : Offset := 1;
      C : Byte;
   begin
      if AES.Initialize
        (Context, (case K'Length is
                      when 16 => "aes128-cbc", when 24 => "aes192-cbc",
                      when 32 => "aes256-cbc", when others => raise Invalid),
         AES.Client_To_Server, K, Zero) /= CryptoLib.Errors.Ok
      then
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

   function S2K (Password : String; Salt : Octets; Cost : Byte; Use_SHA512 : Boolean) return Secret is
      Pattern : Octets := Salt & To_Bytes (Password);
      Buffer : Octets (1 .. 16_384);
      Count : Offset := Offset'Max (Pattern'Length, (16 + Offset (Cost mod 16)) * 2 ** (Natural (Cost / 16) + 6));
      Used : constant Offset := Buffer'Length / Pattern'Length * Pattern'Length;
      Context : Hash.SHA256_Context;
      Wide : Hash.SHA512_Context;
   begin
      for I in 1 .. Used loop
         Buffer (I) := Pattern (Pattern'First + (I - 1) mod Pattern'Length);
      end loop;
      if Use_SHA512 then
         Hash.Initialize_SHA512 (Wide);
      else
         Hash.Initialize_SHA256 (Context);
      end if;
      while Count > 0 loop
         declare
            Size : constant Offset := Offset'Min (Used, Count);
         begin
            if Use_SHA512 then
               Hash.Update (Wide, Buffer (1 .. Size));
            else
               Hash.Update (Context, Buffer (1 .. Size));
            end if;
            Count := Count - Size;
         end;
      end loop;
      Wipe (Buffer);
      Wipe (Pattern);
      if Use_SHA512 then
         declare
            Full : Octets := Octets (Hash.Finalize (Wide));
         begin
            return Result : constant Secret := Full (1 .. 32) do
               Wipe (Full);
            end return;
         end;
      end if;
      return Octets (Hash.Finalize (Context));
   end S2K;

   --  RFC 9580 sections 3.7.1 and 5.5.3. Bound the work requested by
   --  untrusted key packets before allocating Argon2's memory matrix.
   procedure Derive_Protected_Key (Spec : Octets; Password : String; Derived : out Secret) is
      P : constant Offset := Spec'First;
   begin
      if Spec'Length = 11 and then Spec (P) = 3 and then Spec (P + 1) in 8 | 10 then
         Derived := S2K (Password, Spec (P + 2 .. P + 9), Spec (P + 10), Spec (P + 1) = 10);
      elsif Spec'Length = 20 and then Spec (P) = 4 then
         declare
            Passes : constant Natural := Natural (Spec (P + 17));
            Lanes : constant Natural := Natural (Spec (P + 18));
            Exponent : constant Natural := Natural (Spec (P + 19));
            Input : Octets := To_Bytes (Password);
            Status : CryptoLib.Errors.Status;
         begin
            if Passes not in 1 .. 8 or else Lanes not in 1 .. 16 or else Exponent not in 3 .. 18
              or else 2 ** Exponent < 8 * Lanes or else Passes * 2 ** Exponent > 1_048_576
            then
               raise Invalid;
            end if;
            Status := CryptoLib.Argon2.Derive
              (CryptoLib.Argon2.Argon2id, Input, Spec (P + 1 .. P + 16), Passes, 2 ** Exponent, Lanes, Derived);
            Wipe (Input);
            if Status /= CryptoLib.Errors.Ok then
               raise Invalid;
            end if;
         exception
            when others =>
               Wipe (Input);
               raise;
         end;
      else
         raise Invalid;
      end if;
   end Derive_Protected_Key;

   function Nonce_Size (Mode : Byte) return Offset is
     (case Mode is
         when 1 => 16,
         when 2 => 15,
         when 3 => 12,
         when others => raise Invalid);

   procedure Process_AEAD
     (Mode : Byte; K : Secret; Nonce, AAD, Input : Octets; Output : out Octets; Encrypt : Boolean := False) is separate;

   procedure Open_Protected_Secret
     (Packet : Octets; Start : Offset; Tag : Byte; Password : String; Material : out Secret)
   is
      Version : constant Byte := Packet (Packet'First);
      Cipher : constant Offset := Start + (if Version = 6 then 2 else 1);
      Spec : constant Offset := Cipher + (if Version = 6 then 3 else 2);
      N : constant Offset := (if Packet (Spec) = 4 then 20 else 11);
      Nonce : constant Offset := Spec + N;
      Mode : constant Byte := Packet (Cipher + 1);
      Start_Data : constant Offset := Nonce + Nonce_Size (Mode);
      Size : constant Offset := Packet'Last - Start_Data - 15;
      Derived, KEK : Secret;
      Plain : Octets (1 .. 34);
   begin
      if Packet (Start) /= 253 or else Packet (Cipher) /= 9
        or else (if Version = 6 then Size /= 32 or else Offset (Packet (Start + 1)) /= Start_Data - Cipher
                   or else Offset (Packet (Spec - 1)) /= N
                 else Size not in 3 .. 34)
      then
         raise Invalid;
      end if;
      Derive_Protected_Key (Packet (Spec .. Nonce - 1), Password, Derived);
      if CryptoLib.HKDF.Derive
        (CryptoLib.HKDF.SHA256, [1 .. 0 => 0], Derived, [Tag, Version, 9, Mode], KEK) /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      Process_AEAD (Mode, KEK, Packet (Nonce .. Start_Data - 1), [Tag] & Packet (Packet'First .. Start - 1),
                 Packet (Start_Data .. Packet'Last), Plain (1 .. Size));
      Wipe (Derived);
      Wipe (KEK);
      if Version = 6 then
         Material := Plain (1 .. 32);
      else
         if (Offset (Plain (1)) * 256 + Offset (Plain (2)) + 7) / 8 /= Size - 2 then
            raise Invalid;
         end if;
         Material := [others => 0];
         Material (35 - Size .. 32) := Plain (3 .. Size);
      end if;
      Wipe (Plain);
   exception
      when others =>
         Wipe (Derived);
         Wipe (KEK);
         Wipe (Plain);
         raise;
   end Open_Protected_Secret;

   --  RFC 9580 section 5.5.3. V6 has explicit parameter lengths and
   --  native 32-byte secrets, including the little-endian X25519 scalar.
   procedure Extract_V6 (Packet : Octets; Password : String; Material : out Secret) is
      P : constant Offset := Packet'First + 42;
      Derived : Secret;
      Plain : Octets (1 .. 52);
      Public : Secret;
      Actual : Curve.Public_Key;
   begin
      if Packet (P) = 253 then
         Open_Protected_Secret (Packet, P, (if Packet (Packet'First + 5) = 27 then 197 else 199),
                          Password, Plain (1 .. 32));
      else
         if Packet'Length /= 125 or else Packet (P .. P + 1) /= [254, 30]
           or else Packet (P + 3 .. P + 4) /= [11, 3]
           or else Packet (P + 5) not in 8 | 10
         then
            raise Invalid;
         end if;
         Derived := S2K (Password, Packet (P + 6 .. P + 13), Packet (P + 14), Packet (P + 5) = 10);
         Plain := Packet (P + 31 .. Packet'Last);
         Apply_CFB (Derived (1 .. AES_Size (Packet (P + 2))), Packet (P + 15 .. P + 30), Plain);
         Wipe (Derived);
         if not CryptoLib.Constant_Time.Equal (Octets (Hash.SHA1 (Plain (1 .. 32))), Plain (33 .. 52)) then
            raise Invalid;
         end if;
      end if;
      Public := Packet (P - 32 .. P - 1);
      if Packet (Packet'First + 5) = 27 then
         declare
            Computed : Secret;
         begin
            if CryptoLib.Ed25519.Public_Key_From_Seed (Plain (1 .. 32), Computed) /= CryptoLib.Errors.Ok
              or else Computed /= Public
            then
               raise Invalid;
            end if;
         end;
      elsif Curve.Compute_Raw (Curve.Public_Key (Plain (1 .. 32)), [1 => 9, others => 0], Actual)
        /= CryptoLib.Errors.Ok or else Octets (Actual) /= Public
      then
         raise Invalid;
      end if;
      Material := Plain (1 .. 32);
      Wipe (Plain);
   exception
      when others =>
         Wipe (Derived);
         Wipe (Plain);
         raise;
   end Extract_V6;

   procedure Extract (Packet : Octets; Password : String; Item : in out Key; Primary : Boolean) is
      P : constant Offset := Packet'First;
      Public_Length : constant Offset := (if Primary then 51 else 56);
      Start : constant Offset := P + Public_Length;
      Material : Secret;
      Derived : Secret;
      Public : Secret;
   begin
      if Packet (P) /= 4 or else Packet'Length not in Public_Length + 45 .. Public_Length + 89
        or else (Packet (Start) /= 253 and then
                   (Packet (Start) /= 254 or else Packet (Start + 2) /= 3
                    or else Packet (Start + 3) not in 8 | 10
                    or else Packet'Length not in Public_Length + 52 .. Public_Length + 83))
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
      if Packet (Start) = 253 then
         Open_Protected_Secret (Packet, Start, (if Primary then 197 else 199), Password, Material);
      else
         Derived := S2K (Password, Packet (Start + 4 .. Start + 11), Packet (Start + 12), Packet (Start + 3) = 10);
         declare
            Plain : Octets := Decrypt_CFB
              (Derived (1 .. AES_Size (Packet (Start + 1))), Packet (Start + 13 .. Start + 28),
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
      end if;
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

   --  Legacy private keys can be used for restore without a certified user ID.
   --  For uploads only trust an unambiguous choice shared by every signed ID.
   function V4_Compression (Public, Primary, Identities : Octets) return Byte is
      Pos : Offset := Identities'First;
      First, Last, Start : Offset;
      Tag : Byte;
      Method : Byte := 0;
      Modes : aliased Preferences;
   begin
      while Pos <= Identities'Last loop
         Next (Identities, Pos, Tag, First, Last);
         if Tag /= 13 then
            return 0;
         end if;
         declare
            UID : constant Octets := Identities (First .. Last);
            Signed : constant Octets := [153, 0, 51] & Primary
              & [180, 0, 0, Byte (UID'Length / 256), Byte (UID'Length mod 256)] & UID;
         begin
            Start := Pos;
            Next (Identities, Pos, Tag, First, Last);
            if Tag /= 2 or else First = Last or else Identities (First + 1) not in 16 .. 19
              or else not Verify_Signature
                (Public, Signed, Identities (Start .. Last), Identities (First + 1), "",
                 U32 (Primary, Primary'First + 1), Modes => Modes'Access)
              or else Modes.Compression = 0 or else (Method /= 0 and then Method /= Modes.Compression)
            then
               return 0;
            end if;
            Method := Modes.Compression;
         end;
      end loop;
      return Method;
   exception
      when Invalid | Constraint_Error => return 0;
   end V4_Compression;

   function Unlock (Armor, Password : String; Item : out Key) return Boolean is
      Tag : Byte;
      First, Last : Offset;
      Pos : Offset := 1;
      Primary, Subkey : Boolean := False;
      Identities, Start : Offset := 1;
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
            Start := Pos;
            Next (Data, Pos, Tag, First, Last);
            if Tag = 5 and then First = 3 and then Data (First) = 6 then
               declare
                  Info : constant Certificate_Info :=
                    Read_V6 (Data, "", Password, Item.Modern, Item.Signing_Seed, Item.Scalar);
               begin
                  if Length (Info.Subkey_Hash) = 0 then
                     raise Invalid;
                  end if;
                  Item.Public := Item.Modern.Public;
                  Item.Primary_ID := Item.Modern.Fingerprint (1 .. 8);
                  Item.Is_V6 := True;
                  Item.Ready := True;
                  return True;
               end;
            elsif Tag = 5 and then not Primary then
               Extract (Data (First .. Last), Password, Item, True);
               Primary_Packet := Data (First .. First + 50);
               Identities := Pos;
               Primary := True;
            elsif Tag = 7 and then Primary and then not Subkey then
               Extract (Data (First .. Last), Password, Item, False);
               Subkey_Packet := Data (First .. First + 55);
               Item.Modern.Modes.Compression :=
                 V4_Compression (Item.Public, Primary_Packet, Data (Identities .. Start - 1));
               Subkey := True;
            elsif Tag = 2 and then Subkey and then Data (First + 1) = 16#18# then
               declare
                  Packet : constant Octets := Data (Start .. Last);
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

   procedure Derive_X25519 (Ephemeral, Recipient, Shared : Octets; KEK : out Block) is
      Material : Octets (1 .. 96) := Ephemeral & Recipient & Shared;
      Status : CryptoLib.Errors.Status;
   begin
      Status := CryptoLib.HKDF.Derive
        (CryptoLib.HKDF.SHA256, [1 .. 0 => 0], Material, To_Bytes ("OpenPGP X25519"), KEK);
      Wipe (Material);
      if Status /= CryptoLib.Errors.Ok then
         raise Invalid;
      end if;
   end Derive_X25519;

   --  RFC 6637 Curve25519 and RFC 9580 X25519 with AES-256 session keys.
   --  RFC 9580 sections 5.1.1 and 5.1.2. A hidden v3 recipient uses a
   --  zero key ID, whereas v6 omits both key version and fingerprint.
   type Recipient_Kind is (Named, Anonymous, Unrelated);

   function Recipient_Of (Item : Key; Packet : Octets) return Recipient_Kind is
      P : constant Offset := Packet'First;
   begin
      if Packet (P) = 6 then
         if Packet'Length = 76 and then Packet (P + 1) = 0 then
            null;
         elsif Packet'Length /= 109 or else Packet (P + 1 .. P + 2) /= [33, 6] then
            raise Invalid;
         end if;
         if Packet (Packet'Last - 73) /= 25 or else Packet (Packet'Last - 40) /= 40 then
            raise Invalid;
         elsif not Item.Is_V6 then
            return Unrelated;
         elsif Packet (P + 1) = 0 then
            return Anonymous;
         elsif Packet (P + 3 .. P + 34) = Item.Modern.Subkey_Fingerprint then
            return Named;
         end if;
      elsif Packet (P) = 3 then
         if Packet'Length = 84 and then Packet (P + 9) = 25 and then Packet (P + 42 .. P + 43) = [41, 9] then
            if not Item.Is_V6 then
               return Unrelated;
            end if;
         elsif Packet'Length = 94 and then Packet (P + 9 .. P + 12) = [18, 1, 7, 64] and then Packet (P + 45) = 48 then
            if Item.Is_V6 then
               return Unrelated;
            end if;
         else
            raise Invalid;
         end if;
         if Packet (P + 1 .. P + 8) = [1 .. 8 => 0] then
            return Anonymous;
         elsif Packet (P + 1 .. P + 8) =
           (if Item.Is_V6 then Item.Modern.Subkey_Fingerprint (1 .. 8) else Item.Fingerprint (13 .. 20))
         then
            return Named;
         end if;
      else
         raise Invalid;
      end if;
      return Unrelated;
   end Recipient_Of;

   function Session_Length (Size : Natural) return Boolean is (Size in 104 | 116 | 128 | 148);

   procedure Session_Key (Item : Key; Packet : Octets; Result : out Secret) is
      P : constant Offset := Packet'First;
      Shared : Curve.Public_Key;
      KEK : Block;
      Blocks : constant Offset := (if Item.Is_V6 then 4 else 5);
      Data : Octets (1 .. 8 * (Blocks + 1));
      Input, Output : Block;
      Sum : Natural := 0;
   begin
      if Recipient_Of (Item, Packet) = Unrelated then
         raise Invalid;
      end if;
      if Item.Is_V6 then
         declare
            Start : constant Offset := (if Packet (P) = 6 then Packet'Last - 72 else P + 10);
            Public : constant Curve.Public_Key := Curve.Public_Key (Packet (Start .. Start + 31));
         begin
            if Curve.Compute_Raw (Curve.Public_Key (Item.Scalar), Public, Shared) /= CryptoLib.Errors.Ok then
               raise Invalid;
            end if;
            Derive_X25519 (Octets (Public), Item.Modern.Encryption_Key, Octets (Shared), KEK);
            Data := Packet (Packet'Last - 39 .. Packet'Last);
         end;
      else
         if Curve.Compute_Raw (Curve.Public_Key (Item.Scalar), Curve.Public_Key (Packet (P + 13 .. P + 44)),
                               Shared) /= CryptoLib.Errors.Ok
         then
            raise Invalid;
         end if;
         KEK := Octets (Hash.SHA256 ([0, 0, 0, 1] & Octets (Shared) & DH_OID & [18, 3, 1, 8, 7]
                                      & To_Bytes ("Anonymous Sender    ") & Item.Fingerprint)) (1 .. 16);
         Data := Packet (P + 46 .. Packet'Last);
      end if;
      Curve.Clear (Shared);
      for Round in reverse 0 .. 5 loop
         for I in reverse Offset range 1 .. Blocks loop
            Input := Data (1 .. 8) & Data (8 * I + 1 .. 8 * I + 8);
            Input (8) := Input (8) xor Byte (Blocks * Offset (Round) + I);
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
      if not CryptoLib.Constant_Time.Equal (Data (1 .. 8), [1 .. 8 => 166]) then
         raise Invalid;
      end if;
      if Item.Is_V6 then
         Result := Data (9 .. 40);
         Wipe (Data);
         return;
      end if;
      for C of Data (10 .. 41) loop
         Sum := Sum + Natural (C);
      end loop;
      if Data (9) /= 9 or else Sum /= Natural (Data (42)) * 256 + Natural (Data (43))
        or else Data (44 .. 48) /= [1 .. 5 => 5]
      then
         Wipe (Data);
         raise Invalid;
      end if;
      Result := Data (10 .. 41);
      Wipe (Data);
   exception
      when others =>
         Curve.Clear (Shared);
         Wipe (KEK);
         Wipe (Input);
         Wipe (Output);
         Wipe (Data);
         raise;
   end Session_Key;

   --  Inspect the entire recipient list before unwrapping any key. Prefer
   --  an explicit match and never fall back if its key unwrap fails.
   procedure Message_Key
     (Item : Key; Data : in out Octets; K : out Secret; AEAD : out Boolean; First, Last : out Offset)
   is
      type Span is record
         Start, Finish : Offset;
      end record;
      Hidden : array (1 .. 32) of Span;
      Count, Candidates : Natural := 0;
      Match : Span := (0, 0);
      Pos : Offset := Data'First;
      Tag : Byte;
      Version : Byte := 0;
      Limit : Offset := Data'Last;
   begin
      loop
         Next_Data (Data, Limit, Pos, Tag, First, Last);
         exit when Tag = 18;
         if Tag /= 1 or else Count = Hidden'Length then
            raise Invalid;
         end if;
         Count := Count + 1;
         if Count = 1 then
            Version := Data (First);
         elsif Data (First) /= Version then
            raise Invalid;
         end if;
         case Recipient_Of (Item, Data (First .. Last)) is
            when Named =>
               if Match.Start /= 0 then
                  raise Invalid;
               end if;
               Match := (First, Last);
            when Anonymous =>
               Candidates := Candidates + 1;
               Hidden (Candidates) := (First, Last);
            when Unrelated => null;
         end case;
      end loop;
      AEAD := Version = 6;
      if Last /= Limit or else Data (First) /= (if AEAD then 2 else 1) then
         raise Invalid;
      end if;
      if Match.Start /= 0 then
         Session_Key (Item, Data (Match.Start .. Match.Finish), K);
         return;
      end if;
      for I in 1 .. Candidates loop
         begin
            Session_Key (Item, Data (Hidden (I).Start .. Hidden (I).Finish), K);
            return;
         exception
            when Invalid => Wipe (K);
         end;
      end loop;
      raise Invalid;
   end Message_Key;

   procedure Clear (Item : out Content_Key) is
   begin
      Wipe (Item.Value);
      Item.AEAD := False;
      Item.Ready := False;
   end Clear;

   function Unlock_Content
     (Node : Key; Packet, Signature : String; Item : out Content_Key) return Boolean
   is
      Pos : Offset := 1;
      First, Last : Offset;
      Tag : Byte;
   begin
      Clear (Item);
      if not Node.Ready or else not Session_Length (Packet'Length) then
         return False;
      end if;
      declare
         Wire : constant Octets := Decode_Base64 (Packet);
      begin
         Next (Wire, Pos, Tag, First, Last);
         if Tag /= 1 or else Last /= Wire'Last then
            return False;
         end if;
         Item.AEAD := Wire (First) = 6;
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

   function Counter_Bytes (Value : Offset) return Octets is
      Result : Octets (1 .. 8);
      N : Offset := Value;
   begin
      for I in reverse Result'Range loop
         Result (I) := Byte (N mod 256);
         N := N / 256;
      end loop;
      return Result;
   end Counter_Bytes;

   --  RFC 9580 section 5.13.2. Only return a usable length after every
   --  chunk and the final tag over the total plaintext length have verified.
   procedure Open_AEAD_Message (K : Secret; Wire : Octets; Plain : out Octets; Finish : out Offset) is
      P : constant Offset := Wire'First;
      Mode : constant Byte := Wire (P + 2);
      Derived : Octets (1 .. 24 + Nonce_Size (Mode));
      Empty : Octets (1 .. 0);
      Chunk, Size : Offset;
      Pos : Offset := P + 36;
      Output : Offset := Plain'First;
      Index : Offset := 0;
      Info : Octets (1 .. 5);

      procedure Check (Ciphertext, AAD : Octets; Destination : out Octets) is
         OK : Boolean := False;
         procedure Decrypt is
         begin
            Process_AEAD (Mode, Derived (1 .. 32), Derived (33 .. Derived'Last) & Counter_Bytes (Index),
                       AAD, Ciphertext, Destination);
            OK := True;
         exception
            when Invalid | Constraint_Error => OK := False;
         end Decrypt;
      begin
         if Mode = 3 and then Destination'Length > 262_144 then
            --  CryptoLib uses a temporary plaintext array on the stack.
            declare
               task Worker with Storage_Size => 16 * 1024 * 1024;
               task body Worker is
               begin
                  Decrypt;
               end Worker;
            begin
               null;
            end;
         else
            Decrypt;
         end if;
         if not OK then
            raise Invalid;
         end if;
      end Check;
   begin
      if Wire'Length < 69 or else Wire (P .. P + 1) /= [2, 9] or else Wire (P + 3) > 16 then
         raise Invalid;
      end if;
      Info := [16#D2#] & Wire (P .. P + 3);
      Chunk := 2 ** (Natural (Wire (P + 3)) + 6);
      if CryptoLib.HKDF.Derive (CryptoLib.HKDF.SHA256, Wire (P + 4 .. P + 35), K, Info, Derived)
        /= CryptoLib.Errors.Ok
      then
         raise Invalid;
      end if;
      while Pos <= Wire'Last - 16 loop
         Size := Offset'Min (Chunk, Wire'Last - Pos + 1 - 32);
         if Size <= 0 or else Size > Plain'Last - Output + 1 then
            raise Invalid;
         end if;
         Check (Wire (Pos .. Pos + Size + 15), Info, Plain (Output .. Output + Size - 1));
         Pos := Pos + Size + 16;
         Output := Output + Size;
         Index := Index + 1;
      end loop;
      Check (Wire (Pos .. Wire'Last), Info & Counter_Bytes (Output - Plain'First), Empty);
      Wipe (Derived);
      Finish := Output - 1;
   exception
      when others =>
         Wipe (Derived);
         Wipe (Plain);
         raise;
   end Open_AEAD_Message;

   --  RFC 9580 section 5.6. Decode only after the enclosing SEIPD
   --  has authenticated. Reserve one byte to detect excess output even
   --  when a stream still has a checksum to consume at the exact limit.
   procedure Expand_Packet (Packet : Octets; Output : out Octets; Last : out Offset) is
      Source : Offset := Packet'First + 1;

      procedure Inflate is
         Filter : Zlib.Filter_Type;
         Consumed, Produced : Offset;
      begin
         Zlib.Inflate_Init
           (Filter, Header => (if Packet (Packet'First) = 1 then Zlib.Raw_Deflate else Zlib.Zlib_Header));
         while not Zlib.Stream_End (Filter) loop
            if Source <= Packet'Last then
               Zlib.Translate (Filter, Packet (Source .. Packet'Last), Consumed,
                               Output (Last + 1 .. Output'Last), Produced, Zlib.No_Flush);
            else
               Consumed := Source - 1;
               Zlib.Flush (Filter, Output (Last + 1 .. Output'Last), Produced, Zlib.Finish);
            end if;
            if Produced >= Output'Last
              or else (Consumed < Source and then Produced <= Last and then not Zlib.Stream_End (Filter))
            then
               raise Invalid;
            end if;
            Last := Produced;
            Source := Consumed + 1;
         end loop;
         Zlib.Close (Filter);
      exception
         when Zlib.Zlib_Error | Zlib.Status_Error | Invalid =>
            Zlib.Close (Filter, Ignore_Error => True);
            raise Invalid;
      end Inflate;

      procedure Bunzip is
         use type Zlib.Status_Code, Interfaces.Unsigned_64;
         Status : Zlib.Status_Code;
         Size : Interfaces.Unsigned_64;
         procedure Read (Bytes : out Zlib.Byte_Array; Count : out Natural) is
         begin
            Count := Natural (Offset'Min (Bytes'Length, Packet'Last - Source + 1));
            for I in 1 .. Count loop
               Bytes (Bytes'First + I - 1) := Zlib.Byte (Packet (Source));
               Source := Source + 1;
            end loop;
         end Read;
         procedure Collect (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
         begin
            Continue := Bytes'Length < Output'Last - Last;
            if Continue then
               for B of Bytes loop
                  Last := Last + 1;
                  Output (Last) := Byte (B);
               end loop;
            end if;
         end Collect;
      begin
         Zlib.BZip2_Decompress_Stream (Read'Access, Collect'Access, Output'Length - 1, Size, Status);
         if Status /= Zlib.Ok or else Size /= Interfaces.Unsigned_64 (Last - Output'First + 1) then
            raise Invalid;
         end if;
      end Bunzip;
   begin
      Last := Output'First - 1;
      case Packet (Packet'First) is
         when 1 | 2 => Inflate;
         when 3 => Bunzip;
         when others => raise Invalid;
      end case;
      if Source <= Packet'Last or else Last < Output'First then
         raise Invalid;
      end if;
   end Expand_Packet;

   function Read_Block
     (Item : Content_Key; Data : String; Digest : String;
      Write : not null access function (Data : Octets) return Boolean) return Boolean
   is
      type Buffer is access Octets;
      procedure Free is new Ada.Unchecked_Deallocation (Octets, Buffer);
      Wire, Decoded : Buffer;
      Pos : Offset := 1;
      First, Last, Start, Finish : Offset;
      Tag : Byte;
      OK : Boolean;

      procedure Release is
      begin
         if Decoded /= null then
            Wipe (Decoded.all);
            Free (Decoded);
         end if;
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
      Finish := Wire'Last;
      Next_Data (Wire.all, Finish, Pos, Tag, First, Last);
      if Tag /= 18 or else Last /= Finish then
         raise Invalid;
      end if;
      if Item.AEAD then
         Decoded := new Octets (1 .. Wire'Length);
         Open_AEAD_Message (Item.Value, Wire (First .. Last), Decoded.all, Finish);
         Free (Wire);
         Wire := Decoded;
         Decoded := null;
         Pos := 1;
      else
         if Wire (First) /= 1 or else Last - First < 48 then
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
      end if;
      Next_Data (Wire.all, Finish, Pos, Tag, First, Last);
      Check_Tail (Wire (1 .. Finish), Last, Item.AEAD);
      Finish := Last;
      if Tag = 8 then
         --  Six header bytes, six literal fields and a 255-byte filename.
         Decoded := new Octets (1 .. Max_Block_Size + 6 + 6 + 255 + 1);
         Expand_Packet (Wire (First .. Last), Decoded.all, Finish);
         Wipe (Wire.all);
         Free (Wire);
         Wire := Decoded;
         Decoded := null;
         Pos := 1;
         Next_Data (Wire.all, Finish, Pos, Tag, First, Last);
      end if;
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
      Salt_Start : Offset := 0;
      AEAD : Boolean;
   begin
      Token := Null_Unbounded_String;
      if not Item.Ready or else (not Signer.Ready and then not Signer.Verification_Only) then
         return False;
      end if;
      declare
         Data : Octets := Dearmor (Armor, "MESSAGE");
      begin
         Message_Key (Item, Data, K, AEAD, First, Last);
         if Last - First not in 49 .. 4096 then
            raise Invalid;
         end if;
         declare
            Plain : Octets (1 .. 4_096);
            End_Data : Offset;
            Allow_Padding : Boolean := AEAD;
         begin
            if AEAD then
               Open_AEAD_Message (K, Data (First .. Last), Plain, End_Data);
               Pos := 1;
            else
               if Data (First) /= 1 then
                  raise Invalid;
               end if;
               Plain (1 .. Last - First) := Decrypt_CFB (K, Zero, Data (First + 1 .. Last));
               End_Data := Last - First - 22;
               if Plain (15 .. 16) /= Plain (17 .. 18) or else Plain (End_Data + 1 .. End_Data + 2) /= [211, 20]
                 or else not CryptoLib.Constant_Time.Equal
                   (Octets (Hash.SHA1 (Plain (1 .. End_Data + 2))), Plain (End_Data + 3 .. End_Data + 22))
               then
                  raise Invalid;
               end if;
               Pos := 19;
            end if;
            Wipe (K);
            Next_Data (Plain, End_Data, Pos, Tag, First, Last);
            if Tag = 8 then
               Check_Tail (Plain (1 .. End_Data), Last, Allow_Padding);
               Allow_Padding := False;
               declare
                  Expanded : Octets (1 .. Plain'Length + 1);
               begin
                  Expand_Packet (Plain (First .. Last), Expanded, End_Data);
                  Plain (1 .. End_Data) := Expanded (1 .. End_Data);
                  Wipe (Expanded);
               exception
                  when others =>
                     Wipe (Expanded);
                     raise;
               end;
               Pos := 1;
               Next_Data (Plain, End_Data, Pos, Tag, First, Last);
            end if;
            if Signed then
               --  The one-pass header must match the pinned key and trailing signature.
               if Tag /= 4 or else Last - First < 12 or else Plain (First + 1) not in 0 .. 1
                 or else Plain (Last) /= 1
               then
                  raise Invalid;
               end if;
               if Signer.Is_V6 then
                  if Last - First /= 69 or else Plain (First) /= 6
                    or else Plain (First + 2 .. First + 4) /= [10, 27, 32]
                    or else Plain (First + 37 .. Last - 1) /= Signer.Modern.Fingerprint
                  then
                     raise Invalid;
                  end if;
                  Salt_Start := First + 5;
               elsif Last - First /= 12 or else Plain (First) /= 3 or else Plain (First + 3) /= 22 then
                  raise Invalid;
               end if;
               Signature_Type := Plain (First + 1);
               Hash_Algorithm := Plain (First + 2);
               Next_Data (Plain, End_Data, Pos, Tag, First, Last);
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
                  Sig_First, Sig_Last : Offset;
               begin
                  Next (Plain (1 .. End_Data), Pos, Tag, Sig_First, Sig_Last);
                  if Tag /= 2 or else Sig_Last - Sig_First < 5 then
                     raise Invalid;
                  end if;
                  Check_Tail (Plain (1 .. End_Data), Sig_Last, Allow_Padding);
                  End_Data := Sig_Last;
               end;
               declare
                  Signature : constant Octets (1 .. End_Data - Last) := Plain (Last + 1 .. End_Data);
                  Start : constant Offset := (if Signature (2) < 192 then 3 else 4);
               begin
                  if Signature'Length < 8 or else Signature (Start + 3) /= Hash_Algorithm
                    or else (Signer.Is_V6 and then
                               (Signature'Length < 96 or else Plain (Salt_Start .. Salt_Start + 31)
                                /= Signature (Signature'Last - 95 .. Signature'Last - 64)))
                    or else not Verify_With_Key (Signer, Plain (First .. Last), Signature, Signature_Type)
                  then
                     raise Invalid;
                  end if;
               end;
            else
               Check_Tail (Plain (1 .. End_Data), Last, Allow_Padding);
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
   function Verify_Block_Signature
     (Node, Signer : Key; Plain : Octets; Encrypted : String) return Boolean
   is
      Detached : Unbounded_String;
   begin
      --  EncSignature encloses a detached binary signature over the original
      --  file bytes. The node decrypts it, the trusted address key verifies it.
      return (Signer.Ready or else Signer.Verification_Only)
        and then Open_Token (Node, Encrypted, Detached)
        and then Verify_With_Key (Signer, Plain, To_Bytes (To_String (Detached)), 0);
   exception
      when Invalid | Constraint_Error => return False;
   end Verify_Block_Signature;

   package body Writer is separate;
end Proton_Drive.OpenPGP;
