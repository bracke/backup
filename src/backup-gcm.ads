with Ada.Streams;

private with CryptoLib.Ciphers;
private with Interfaces;

--  AES-256-GCM in pieces. CryptoLib seals only a complete message held in
--  memory, which an archive can be too large for. The result is the same.
package Backup.GCM is
   use type Ada.Streams.Stream_Element_Offset;

   --  The counter of GCM has 32 bits, and two blocks are taken.
   Maximum_Length : constant := 2 ** 36 - 32;

   subtype Key_Bytes is Ada.Streams.Stream_Element_Array (1 .. 32);
   subtype Nonce_Bytes is Ada.Streams.Stream_Element_Array (1 .. 12);
   subtype Tag_Bytes is Ada.Streams.Stream_Element_Array (1 .. 16);

   type Context is limited private;

   procedure Initialize
     (Item  : out Context;
      Key   : Key_Bytes;
      Nonce : Nonce_Bytes;
      Ok    : out Boolean);

   --  Encrypt or decrypt the next bytes. Every piece but the last must have a
   --  multiple of 16 bytes.
   procedure Apply
     (Item : in out Context;
      Data : in out Ada.Streams.Stream_Element_Array;
      Ok   : out Boolean);

   --  Add encrypted bytes to the tag, in pieces as for Apply.
   procedure Authenticate
     (Item       : in out Context;
      Ciphertext : Ada.Streams.Stream_Element_Array);

   --  The tag over everything authenticated so far.
   function Tag (Item : Context) return Tag_Bytes;

private
   use type Interfaces.Unsigned_64;

   type Context is limited record
      Cipher         : CryptoLib.Ciphers.Cipher_State;
      Mask           : Tag_Bytes := [others => 0];
      H_High, H_Low  : Interfaces.Unsigned_64 := 0;
      Y_High, Y_Low  : Interfaces.Unsigned_64 := 0;
      Length         : Interfaces.Unsigned_64 := 0;
   end record;
end Backup.GCM;
