with CryptoLib.Random;
--  Restricted OpenPGP v4 reader for Proton's legacy Curve25519 keys.
--  This is not a general keyring or a trust policy for untrusted signers.
package Proton_Drive.OpenPGP is
   subtype Octets is Ada.Streams.Stream_Element_Array;
   Max_Block_Size : constant := 4 * 1024 * 1024;
   Max_Wire_Size : constant := Max_Block_Size + 65_536;
   type Key is limited private;
   type Content_Key is limited private;
   procedure Clear (Item : out Content_Key);
   function Unlock_Content (Node : Key; Packet, Signature : String; Item : out Content_Key) return Boolean;
   function Read_Block
     (Item : Content_Key; Data : String; Digest : String;
      Write : not null access function (Data : Octets) return Boolean) return Boolean;
   function Verify_Packet
     (Signer, Data, Packet : Octets; Kind : Ada.Streams.Stream_Element) return Boolean;
   function Verify (Item : Key; Text, Signature : String) return Boolean;
   function Unlock (Armor, Password : String; Item : out Key) return Boolean;
   procedure Clear (Item : out Key);
   function Open_Token
     (Item : Key; Armor : String; Token : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;
   function Open_Signed
     (Item, Signer : Key; Armor : String; Value : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;
   package Writer is
      type Node_Data is record
         Private_Key, Token, Token_Signature : Ada.Strings.Unbounded.Unbounded_String;
      end record;
      procedure Generate
        (Random : in out CryptoLib.Random.Random_Source; Parent, Signer : Key;
         Node : out Key; Data : out Node_Data);
      procedure New_Content
        (Random : in out CryptoLib.Random.Random_Source; Node : Key; Item : out Content_Key;
         Packet, Signature : out Ada.Strings.Unbounded.Unbounded_String);
      function Sign (Item : Key; Data : String) return String;
      function Enclose
        (Random : in out CryptoLib.Random.Random_Source; Recipient : Key; Data : String) return String;
      function Seal
        (Random : in out CryptoLib.Random.Random_Source; Recipient, Signer : Key; Data : String) return String;
      function Passphrase (Random : in out CryptoLib.Random.Random_Source) return String;
      procedure Encrypt_Block
        (Random : in out CryptoLib.Random.Random_Source; Node, Signer : Key; Content : Content_Key;
         Plain : String; Wire, Signature : out Ada.Strings.Unbounded.Unbounded_String);
   end Writer;
private
   type Content_Key is limited record
      Value : Octets (1 .. 32) := [others => 0];
      Ready : Boolean := False;
   end record;
   type Key is limited record
      Signing_Seed, Public, Scalar : Octets (1 .. 32) := [others => 0];
      Primary_ID : Octets (1 .. 8) := [others => 0];
      Fingerprint : Octets (1 .. 20) := [others => 0];
      Ready : Boolean := False;
   end record;
end Proton_Drive.OpenPGP;
