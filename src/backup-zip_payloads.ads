with Ada.Streams;
with Interfaces;

with Backup.Zip_Images;

--  Decrypts and decompresses one archive entry in small pieces, so that the
--  size of an entry does not matter. Used by both verify and restore.
package Backup.Zip_Payloads is

   type AES_Extra_Info is record
      Present       : Boolean := False;
      Valid         : Boolean := False;
      Strength      : Natural := 0;
      Actual_Method : Interfaces.Unsigned_16 := 0;
   end record;

   --  Find the WinZip AES record in the extra field at First .. Last.
   function Parse_AES_Extra
     (Archive : Backup.Zip_Images.Image;
      First   : Ada.Streams.Stream_Element_Offset;
      Last    : Ada.Streams.Stream_Element_Offset) return AES_Extra_Info;

   type Payload is record
      First             : Ada.Streams.Stream_Element_Offset;
      Compressed_Size   : Interfaces.Unsigned_64;
      Uncompressed_Size : Interfaces.Unsigned_64;
      Method            : Interfaces.Unsigned_16;  --  Inside any AES wrapper
      AES_Strength      : Natural := 0;            --  Zero without AES
      Flags             : Interfaces.Unsigned_16;
      Crc32             : Interfaces.Unsigned_32;
      Dos_Time          : Interfaces.Unsigned_16;
   end record;

   type Decode_Status is
     (Decode_Ok,
      Decode_Too_Short,      --  No room for the encryption fields
      Decode_Wrong_Password, --  Or, for AES, changed content
      Decode_Corrupt,
      Decode_Unsupported);

   --  Pass the plain content of Item to Consumer in order. Crc32 and Size
   --  describe that content; the caller compares them. Content reaches
   --  Consumer before its checksum is known. AES entries are authenticated
   --  first. Exceptions of Consumer propagate.
   procedure Decode
     (Archive  : Backup.Zip_Images.Image;
      Item     : Payload;
      Password : String;
      Consumer : not null access procedure (Bytes : Ada.Streams.Stream_Element_Array);
      Crc32    : out Interfaces.Unsigned_32;
      Size     : out Interfaces.Unsigned_64;
      Status   : out Decode_Status);

end Backup.Zip_Payloads;
