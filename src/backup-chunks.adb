with Ada.Streams.Stream_IO;

with CryptoLib.Checksums;
with CryptoLib.Hashes;

package body Backup.Chunks is
   use Ada.Streams;
   use Interfaces;

   type Gear_Table is array (Stream_Element) of Unsigned_64;

   --  Fixed pseudo-random numbers (SplitMix64), the same in every build.
   function Make_Gear return Gear_Table is
      State, Value : Unsigned_64 := 0;
   begin
      return Result : Gear_Table do
         for Item of Result loop
            State := State + 16#9E37_79B9_7F4A_7C15#;
            Value := State;
            Value := (Value xor Shift_Right (Value, 30)) * 16#BF58_476D_1CE4_E5B9#;
            Value := (Value xor Shift_Right (Value, 27)) * 16#94D0_49BB_1331_11EB#;
            Item := Value xor Shift_Right (Value, 31);
         end loop;
      end return;
   end Make_Gear;

   Gear : constant Gear_Table := Make_Gear;

   --  The top 17 bits depend on the last 47 to 64 bytes. They are all zero once
   --  in 128 KiB on average.
   Cut_Mask : constant Unsigned_64 := 16#FFFF_8000_0000_0000#;

   function Hex (Bytes : CryptoLib.Hashes.SHA256_Digest) return Digest is
      Digits_Of : constant String := "0123456789abcdef";
   begin
      return Result : Digest do
         for I in Bytes'Range loop
            Result (2 * I - 1) := Digits_Of (Natural (Bytes (I)) / 16 + 1);
            Result (2 * I) := Digits_Of (Natural (Bytes (I)) mod 16 + 1);
         end loop;
      end return;
   end Hex;

   function Read_File (Path : String; Content : out File_Content) return Boolean is
      File      : Stream_IO.File_Type;
      Buffer    : Stream_Element_Array (1 .. 65_536);
      Last      : Stream_Element_Offset;
      First     : Stream_Element_Offset;
      Whole     : CryptoLib.Hashes.SHA256_Context;
      Part      : CryptoLib.Hashes.SHA256_Context;
      Crc       : CryptoLib.Checksums.CRC32_State;
      Rolling   : Unsigned_64 := 0;
      Length    : Unsigned_64 := 0;

      procedure End_Chunk is
      begin
         Content.Chunks.Append (Chunk'(Length, Hex (CryptoLib.Hashes.Finalize (Part))));
         CryptoLib.Hashes.Initialize_SHA256 (Part);
         Rolling := 0;
         Length := 0;
      end End_Chunk;
   begin
      Content := (others => <>);
      CryptoLib.Hashes.Initialize_SHA256 (Whole);
      CryptoLib.Hashes.Initialize_SHA256 (Part);
      CryptoLib.Checksums.CRC32_Reset (Crc);
      Stream_IO.Open (File, Stream_IO.In_File, Path, Form => "shared=no");
      loop
         Stream_IO.Read (File, Buffer, Last);
         exit when Last < Buffer'First;
         CryptoLib.Hashes.Update (Whole, Buffer (1 .. Last));
         CryptoLib.Checksums.CRC32_Update (Crc, Buffer (1 .. Last));
         Content.Size := Content.Size + Unsigned_64 (Last);

         First := 1;
         for I in 1 .. Last loop
            Rolling := Shift_Left (Rolling, 1) + Gear (Buffer (I));
            Length := Length + 1;
            if Length >= Smallest_Chunk
              and then ((Rolling and Cut_Mask) = 0 or else Length = Largest_Chunk)
            then
               CryptoLib.Hashes.Update (Part, Buffer (First .. I));
               End_Chunk;
               First := I + 1;
            end if;
         end loop;
         if First <= Last then
            CryptoLib.Hashes.Update (Part, Buffer (First .. Last));
         end if;
      end loop;
      Stream_IO.Close (File);
      if Length > 0 then
         End_Chunk;
      end if;
      if Content.Size > 0 then
         Content.Crc32 := CryptoLib.Checksums.CRC32_Value (Crc);
      end if;
      Content.SHA256 := Hex (CryptoLib.Hashes.Finalize (Whole));
      return True;
   exception
      when others =>
         if Stream_IO.Is_Open (File) then
            Stream_IO.Close (File);
         end if;
         return False;
   end Read_File;

   function Copy_Chunks
     (Source : String;
      Target : String;
      Wanted : Placed_Chunk_Vectors.Vector) return Copy_Status
   is
      use type Stream_IO.Count;
      Input, Output : Stream_IO.File_Type;
      Buffer        : Stream_Element_Array (1 .. 65_536);

      function Copy_All return Copy_Status is
         Last      : Stream_Element_Offset;
         Remaining : Unsigned_64;
         Hash      : CryptoLib.Hashes.SHA256_Context;
      begin
         for Item of Wanted loop
            CryptoLib.Hashes.Initialize_SHA256 (Hash);
            Stream_IO.Set_Index (Input, Stream_IO.Count (Item.Offset) + 1);
            Remaining := Item.Block.Length;
            while Remaining > 0 loop
               Stream_IO.Read
                 (Input,
                  Buffer (1 .. Stream_Element_Offset (Unsigned_64'Min (Remaining, Buffer'Length))), Last);
               if Last < 1 then
                  return Source_Changed;
               end if;
               CryptoLib.Hashes.Update (Hash, Buffer (1 .. Last));
               Stream_IO.Write (Output, Buffer (1 .. Last));
               Remaining := Remaining - Unsigned_64 (Last);
            end loop;
            if Hex (CryptoLib.Hashes.Finalize (Hash)) /= Item.Block.SHA256 then
               return Source_Changed;
            end if;
         end loop;
         return Copied;
      end Copy_All;
   begin
      Stream_IO.Open (Input, Stream_IO.In_File, Source, Form => "shared=no");
      Stream_IO.Create (Output, Stream_IO.Out_File, Target, Form => "shared=no");
      return Status : constant Copy_Status := Copy_All do
         Stream_IO.Close (Input);
         Stream_IO.Close (Output);
      end return;
   exception
      when others =>
         if Stream_IO.Is_Open (Input) then
            Stream_IO.Close (Input);
         end if;
         if Stream_IO.Is_Open (Output) then
            Stream_IO.Close (Output);
         end if;
         return Copy_Failed;
   end Copy_Chunks;
end Backup.Chunks;
