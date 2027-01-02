with Ada.Exceptions;

with CryptoLib.Checksums;
with CryptoLib.Ciphers;
with CryptoLib.Errors;
with CryptoLib.Macs;
with Zlib;

package body Backup.Zip_Payloads is
   use Ada.Streams;
   use Interfaces;
   use type CryptoLib.Errors.Status;
   use type Zlib.Status_Code;

   Chunk_Size : constant := 16_384;

   AES_Verifier_Length : constant := 2;
   AES_Tag_Length      : constant := 10;

   Corrupt_Payload : exception;

   function AES_Key_Length (Strength : Natural) return Stream_Element_Offset is
     (case Strength is when 1 => 16, when 2 => 24, when 3 => 32, when others => 0);

   function AES_Salt_Length (Strength : Natural) return Stream_Element_Offset is
     (case Strength is when 1 => 8, when 2 => 12, when 3 => 16, when others => 0);

   function Parse_AES_Extra
     (Archive : Backup.Zip_Images.Image;
      First   : Stream_Element_Offset;
      Last    : Stream_Element_Offset) return AES_Extra_Info
   is
      Pos : Stream_Element_Offset := First;
   begin
      while Pos + 3 <= Last loop
         declare
            Header_Id : constant Unsigned_16 := Archive.U16_At (Pos);
            Size      : constant Unsigned_16 := Archive.U16_At (Pos + 2);
            Start     : constant Stream_Element_Offset := Pos + 4;
            Stop      : constant Stream_Element_Offset :=
              Start + Stream_Element_Offset (Size) - 1;
         begin
            if Stop > Last then
               return (Present => Header_Id = 16#9901#, others => <>);
            elsif Header_Id = 16#9901# then
               if Size /= 7
                 or else Archive (Start + 2) /= Character'Pos ('A')
                 or else Archive (Start + 3) /= Character'Pos ('E')
               then
                  return (Present => True, others => <>);
               end if;
               declare
                  Strength : constant Natural := Natural (Archive.Byte_At (Start + 4));
               begin
                  return
                    (Present       => True,
                     Valid         => AES_Key_Length (Strength) /= 0,
                     Strength      => Strength,
                     Actual_Method => Archive.U16_At (Start + 5));
               end;
            end if;
            Pos := Stop + 1;
         end;
      end loop;
      return (others => <>);
   end Parse_AES_Extra;

   --  Traditional PKZIP encryption

   type Zipcrypto_Keys is record
      Key_0 : Unsigned_32 := 16#1234_5678#;
      Key_1 : Unsigned_32 := 16#2345_6789#;
      Key_2 : Unsigned_32 := 16#3456_7890#;
   end record;

   function CRC_Step (Crc : Unsigned_32; B : Stream_Element) return Unsigned_32 is
      Value : Unsigned_32 := Crc xor Unsigned_32 (B);
   begin
      for Bit in 1 .. 8 loop
         Value := Shift_Right (Value, 1)
           xor (if (Value and 1) /= 0 then 16#EDB8_8320# else 0);
      end loop;
      return Value;
   end CRC_Step;

   procedure Update (Keys : in out Zipcrypto_Keys; B : Stream_Element) is
   begin
      Keys.Key_0 := CRC_Step (Keys.Key_0, B);
      Keys.Key_1 := (Keys.Key_1 + (Keys.Key_0 and 16#FF#)) * 134_775_813 + 1;
      Keys.Key_2 := CRC_Step (Keys.Key_2, Stream_Element (Shift_Right (Keys.Key_1, 24)));
   end Update;

   procedure Decrypt (Keys : in out Zipcrypto_Keys; Data : in out Stream_Element_Array) is
      Temp : Unsigned_32;
   begin
      for B of Data loop
         Temp := (Keys.Key_2 or 2) and 16#FFFF#;
         B := B xor Stream_Element (Shift_Right (Temp * (Temp xor 1), 8) and 16#FF#);
         Update (Keys, B);
      end loop;
   end Decrypt;

   --  WinZip AES: counter mode with a little-endian counter that starts at 1.
   --  CryptoLib streams only the big-endian form, so each counter block goes
   --  through CBC with the previous output cancelled out.

   subtype AES_Block is Stream_Element_Array (1 .. 16);

   type AES_Stream is record
      Cipher  : CryptoLib.Ciphers.Cipher_State;
      Counter : Unsigned_64 := 0;
      Pad     : AES_Block := [others => 0];
      Used    : Stream_Element_Offset := 16;
   end record;

   procedure Decrypt (Stream : in out AES_Stream; Data : in out Stream_Element_Array) is
      Block : AES_Block;
   begin
      for B of Data loop
         if Stream.Used = 16 then
            Stream.Counter := Stream.Counter + 1;
            Block := Stream.Pad;
            for I in 0 .. 7 loop
               Block (Stream_Element_Offset (I + 1)) := Block (Stream_Element_Offset (I + 1))
                 xor Stream_Element (Shift_Right (Stream.Counter, 8 * I) and 16#FF#);
            end loop;
            if CryptoLib.Ciphers.Encrypt (Stream.Cipher, Block, Stream.Pad)
              /= CryptoLib.Errors.Ok
            then
               raise Corrupt_Payload with "AES decryption failed";
            end if;
            Stream.Used := 0;
         end if;
         Stream.Used := Stream.Used + 1;
         B := B xor Stream.Pad (Stream.Used);
      end loop;
   end Decrypt;

   function To_Bytes (Text : String) return Stream_Element_Array is
      Result : Stream_Element_Array (1 .. Text'Length);
   begin
      for I in Result'Range loop
         Result (I) := Character'Pos (Text (Text'First + Natural (I - 1)));
      end loop;
      return Result;
   end To_Bytes;

   procedure Decode
     (Archive  : Backup.Zip_Images.Image;
      Item     : Payload;
      Password : String;
      Consumer : not null access procedure (Bytes : Stream_Element_Array);
      Crc32    : out Unsigned_32;
      Size     : out Unsigned_64;
      Status   : out Decode_Status)
   is
      type Protection is (Plain, Zipcrypto, AES);
      Kind : constant Protection :=
        (if Item.AES_Strength /= 0 then AES
         elsif (Item.Flags and 1) /= 0 then Zipcrypto
         else Plain);

      Overhead : constant Unsigned_64 :=
        (case Kind is
            when Plain     => 0,
            when Zipcrypto => 12,
            when AES       =>
              Unsigned_64 (AES_Salt_Length (Item.AES_Strength))
              + AES_Verifier_Length + AES_Tag_Length);

      Crc       : CryptoLib.Checksums.CRC32_State;
      Keys      : Zipcrypto_Keys;
      Stream    : AES_Stream;
      Next      : Stream_Element_Offset := Item.First;
      Remaining : Unsigned_64 := 0;

      Consumer_Failed : Boolean := False;
      Failure         : Ada.Exceptions.Exception_Occurrence;

      --  Next decrypted bytes; Last is below Buffer'First at the end.
      procedure Read (Buffer : out Stream_Element_Array; Last : out Stream_Element_Offset) is
         Count : constant Stream_Element_Offset :=
           Stream_Element_Offset (Unsigned_64'Min (Buffer'Length, Remaining));
      begin
         Last := Buffer'First + Count - 1;
         Archive.Read (Next, Buffer (Buffer'First .. Last));
         case Kind is
            when Plain     => null;
            when Zipcrypto => Decrypt (Keys, Buffer (Buffer'First .. Last));
            when AES       => Decrypt (Stream, Buffer (Buffer'First .. Last));
         end case;
         Next := Next + Count;
         Remaining := Remaining - Unsigned_64 (Count);
      end Read;

      procedure Deliver (Bytes : Stream_Element_Array) is
      begin
         --  Stop a damaged or hostile stream from growing without limit.
         if Item.Method /= 0 and then Bytes'Length > Item.Uncompressed_Size - Size then
            raise Corrupt_Payload with "content is longer than its declared size";
         end if;
         Size := Size + Bytes'Length;
         CryptoLib.Checksums.CRC32_Update (Crc, Bytes);
         Consumer (Bytes);
      exception
         when Corrupt_Payload =>
            raise;
         when Error : others =>
            --  The codecs turn exceptions into status codes.
            Consumer_Failed := True;
            Ada.Exceptions.Save_Occurrence (Failure, Error);
            raise;
      end Deliver;

      procedure Read_Codec (Bytes : out Zlib.Byte_Array; Count : out Natural) is
         Buffer : Stream_Element_Array
           (1 .. Stream_Element_Offset (Natural'Min (Bytes'Length, Chunk_Size)));
         Last   : Stream_Element_Offset;
      begin
         Read (Buffer, Last);
         Count := Natural (Last);
         for I in 1 .. Count loop
            Bytes (Bytes'First + I - 1) := Zlib.Byte (Buffer (Stream_Element_Offset (I)));
         end loop;
      end Read_Codec;

      procedure Deliver_Codec (Bytes : Zlib.Byte_Array) is
         Buffer : Stream_Element_Array (1 .. Chunk_Size);
         Pos    : Natural := Bytes'First;
         Count  : Natural;
      begin
         while Pos <= Bytes'Last loop
            Count := Natural'Min (Chunk_Size, Bytes'Last - Pos + 1);
            for I in 0 .. Count - 1 loop
               Buffer (Stream_Element_Offset (I + 1)) := Stream_Element (Bytes (Pos + I));
            end loop;
            Deliver (Buffer (1 .. Stream_Element_Offset (Count)));
            Pos := Pos + Count;
         end loop;
      end Deliver_Codec;

      procedure Consume_Codec (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
         pragma Unreferenced (Continue);
      begin
         Deliver_Codec (Bytes);
      end Consume_Codec;

      procedure Copy_Stored is
         Buffer : Stream_Element_Array (1 .. Chunk_Size);
         Last   : Stream_Element_Offset;
      begin
         while Remaining > 0 loop
            Read (Buffer, Last);
            Deliver (Buffer (1 .. Last));
         end loop;
      end Copy_Stored;

      procedure Inflate is
         Filter   : Zlib.Filter_Type;
         Input    : Stream_Element_Array (1 .. Chunk_Size);
         In_First : Stream_Element_Offset := 1;
         In_Last  : Stream_Element_Offset := 0;
         Used     : Stream_Element_Offset;
         Output   : Stream_Element_Array (1 .. Chunk_Size);
         Out_Last : Stream_Element_Offset;
         Moved    : Boolean;
      begin
         Zlib.Inflate_Init (Filter, Header => Zlib.Raw_Deflate);
         while not Zlib.Stream_End (Filter) loop
            if In_First > In_Last and then Remaining > 0 then
               Read (Input, In_Last);
               In_First := 1;
            end if;
            if In_First <= In_Last then
               Zlib.Translate
                 (Filter, Input (In_First .. In_Last), Used, Output, Out_Last,
                  (if Remaining = 0 then Zlib.Finish else Zlib.No_Flush));
               Moved := Used >= In_First;
               if Moved then
                  In_First := Used + 1;
               end if;
            else
               Zlib.Flush (Filter, Output, Out_Last, Zlib.Finish);
               Moved := False;
            end if;
            if Out_Last >= Output'First then
               Deliver (Output (Output'First .. Out_Last));
            elsif not Moved and then not Zlib.Stream_End (Filter) then
               raise Corrupt_Payload with "deflate data ends early";
            end if;
         end loop;
         if In_First <= In_Last or else Remaining > 0 then
            raise Corrupt_Payload with "data follows the deflate stream";
         end if;
         Zlib.Close (Filter);
      exception
         when others =>
            Zlib.Close (Filter, Ignore_Error => True);
            raise;
      end Inflate;

      procedure Expand_External is
         Decoded : Unsigned_64;
         Code    : Zlib.Status_Code;
      begin
         Zlib.ZIP_Member_Decompress_Stream
           (Read_Codec'Access, Consume_Codec'Access, Item.Method,
            Item.Uncompressed_Size, Decoded, Code, Item.Flags,
            Max_Window_Bytes =>
              (if Item.Method in 20 | 93 then 128 * 1_024 * 1_024 else Positive'Last));
         if Code /= Zlib.Ok then
            raise Corrupt_Payload with Zlib.Status_Image (Code);
         elsif Remaining /= 0 then
            raise Corrupt_Payload with "data follows the compressed content";
         end if;
      end Expand_External;

      --  Check the password and, for AES, the whole entry. Leaves Next and
      --  Remaining at the compressed content.
      function Unlock return Boolean is
      begin
         case Kind is
            when Plain =>
               return True;

            when Zipcrypto =>
               if Password = "" then
                  return False;
               end if;
               for Ch of Password loop
                  Update (Keys, Character'Pos (Ch));
               end loop;
               declare
                  Header : Stream_Element_Array (1 .. 12);
               begin
                  Archive.Read (Item.First, Header);
                  Decrypt (Keys, Header);
                  Next := Item.First + 12;
                  return Header (12) =
                    (if (Item.Flags and 8) /= 0
                     then Stream_Element (Shift_Right (Item.Dos_Time, 8))
                     else Stream_Element (Shift_Right (Item.Crc32, 24)));
               end;

            when AES =>
               declare
                  Key_Length : constant Stream_Element_Offset :=
                    AES_Key_Length (Item.AES_Strength);
                  Salt       : Stream_Element_Array
                    (1 .. AES_Salt_Length (Item.AES_Strength));
                  Verifier   : Stream_Element_Array (1 .. AES_Verifier_Length);
                  Expected   : Stream_Element_Array (1 .. AES_Tag_Length);
                  Derived    : Stream_Element_Array
                    (1 .. 2 * Key_Length + AES_Verifier_Length);
                  Mac        : CryptoLib.Macs.HMAC_SHA1_Context;
                  Digest     : CryptoLib.Macs.HMAC_SHA1_Digest;
                  Buffer     : Stream_Element_Array (1 .. Chunk_Size);
                  Pos        : Stream_Element_Offset;
                  Left       : Unsigned_64 := Remaining;
                  Count      : Stream_Element_Offset;
                  Difference : Stream_Element := 0;
               begin
                  if Password = "" then
                     return False;
                  end if;
                  Archive.Read (Item.First, Salt);
                  Archive.Read (Item.First + Salt'Length, Verifier);
                  Derived := CryptoLib.Macs.PBKDF2_HMAC_SHA1
                    (To_Bytes (Password), Salt, 1_000, Natural (Derived'Length));
                  if Derived (2 * Key_Length + 1 .. Derived'Last) /= Verifier then
                     return False;
                  end if;

                  Next := Item.First + Salt'Length + Verifier'Length;
                  Pos := Next;
                  CryptoLib.Macs.Initialize_HMAC_SHA1
                    (Mac, Derived (Key_Length + 1 .. 2 * Key_Length));
                  while Left > 0 loop
                     Count := Stream_Element_Offset (Unsigned_64'Min (Chunk_Size, Left));
                     Archive.Read (Pos, Buffer (1 .. Count));
                     CryptoLib.Macs.Update (Mac, Buffer (1 .. Count));
                     Pos := Pos + Count;
                     Left := Left - Unsigned_64 (Count);
                  end loop;
                  Digest := CryptoLib.Macs.Finalize (Mac);
                  Archive.Read (Pos, Expected);
                  for I in 0 .. AES_Tag_Length - 1 loop
                     Difference := Difference
                       or (Digest (Digest'First + I)
                           xor Expected (Stream_Element_Offset (I + 1)));
                  end loop;
                  if Difference /= 0 then
                     return False;
                  end if;
                  return CryptoLib.Ciphers.Initialize
                    (Stream.Cipher,
                     (case Item.AES_Strength is
                         when 1      => "aes128-cbc",
                         when 2      => "aes192-cbc",
                         when others => "aes256-cbc"),
                     CryptoLib.Ciphers.Client_To_Server,
                     Derived (1 .. Key_Length), AES_Block'[others => 0]) = CryptoLib.Errors.Ok;
               end;
         end case;
      end Unlock;
   begin
      Crc32 := 0;
      Size := 0;
      Status := Decode_Corrupt;
      CryptoLib.Checksums.CRC32_Reset (Crc);

      if Item.Compressed_Size < Overhead then
         Status := Decode_Too_Short;
         return;
      end if;
      Remaining := Item.Compressed_Size - Overhead;
      if not Unlock then
         Status := Decode_Wrong_Password;
         return;
      end if;

      case Item.Method is
         when 0       => Copy_Stored;
         when 8       => Inflate;
         when 12 | 14 | 20 | 93 | 98 =>
            Expand_External;
         when others  =>
            Status := Decode_Unsupported;
            return;
      end case;

      if Consumer_Failed then
         Ada.Exceptions.Reraise_Occurrence (Failure);
      end if;
      --  AE-2 entries store no checksum. Authentication covered their content.
      Crc32 :=
        (if Size = 0 or else (Kind = AES and then Item.Crc32 = 0) then 0
         else CryptoLib.Checksums.CRC32_Value (Crc));
      Status := Decode_Ok;
   exception
      when others =>
         if Consumer_Failed then
            Ada.Exceptions.Reraise_Occurrence (Failure);
         end if;
         Status := Decode_Corrupt;
   end Decode;
end Backup.Zip_Payloads;
