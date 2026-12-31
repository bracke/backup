with CryptoLib.Random;
--  Restricted OpenPGP v4 reader with v6 Ed25519 signature verification.
--  This is not a general keyring or a trust policy for untrusted signers.
package Proton_Drive.OpenPGP is
   subtype Octets is Ada.Streams.Stream_Element_Array;
   Max_Block_Size : constant := 4 * 1024 * 1024;
   Max_Wire_Size : constant := Max_Block_Size + 65_536;
   type Key is limited private;
   type Content_Key is limited private;
   procedure Clear (Item : out Content_Key);
   function Unlock_Content
     (Node : Key; Packet, Signature : String; Item : out Content_Key) return Boolean;
   function Read_Block
     (Item : Content_Key; Data : String; Digest : String;
      Write : not null access function (Data : Octets) return Boolean) return Boolean;
   function Verify_Block_Signature
     (Node, Signer : Key; Plain : Octets; Encrypted : String) return Boolean;
   function Verify_Packet
     (Signer, Data, Packet : Octets; Kind : Ada.Streams.Stream_Element) return Boolean;
   function Verify (Item : Key; Text, Signature : String) return Boolean;
   function Valid_Email (Email : String) return Boolean;
   --  The caller pins a trusted Ed25519 primary key. This key is
   --  verification-only and cannot decrypt or sign.
   type Certificate_Info is record
      Fingerprint, Primary_Hash, Subkey_Hash : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   function Inspect_Certificate (Armor, Email : String; Signer : out Key) return Certificate_Info;
   --  V6 public keys support verification and invitation encryption.
   subtype Mode_ID is Ada.Streams.Stream_Element range 0 .. 3;
   type Mode_Set is array (Mode_ID range 1 .. 3) of Boolean;
   type Preferences is record
      Preferred : Mode_ID := 0;
      Compression : Ada.Streams.Stream_Element range 0 .. 3 := 0;
      Supported : Mode_Set := [others => False];
   end record;
   type Companion_Key is private;
   type Companion_Keys is array (Positive range <>) of Companion_Key;
   function Inspect_Companion (Armor, Email : String; Signer : out Companion_Key) return Certificate_Info;
   function Verify_Key_List
     (Signer : Key; Data, Signature : String; Signed_At : access Long_Long_Integer := null;
      Companions : Companion_Keys := []; Require_V6 : Boolean := False) return Boolean;
   function Verify_V6_Key_List
     (Signers : Companion_Keys; Data, Signature : String; Signed_At : out Long_Long_Integer) return Boolean;
   function Check_Certificate (Armor, Email : String; Can_Invite : out Boolean) return String;
   function Import_Signer (Armor, Email : String; Item : out Key) return Boolean;
   function Unlock (Armor, Password : String; Item : out Key) return Boolean;
   procedure Clear (Item : out Key);
   --  Retain only public verification material from an unlocked address key.
   procedure Copy_Verifier (Source : Key; Target : out Key);
   function Open_Token
     (Item : Key; Armor : String; Token : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;
   function Open_Signed
     (Item, Signer : Key; Armor : String; Value : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;
   package Writer is
      type Node_Data is record
         Private_Key, Public_Key, Token, Token_Signature : Ada.Strings.Unbounded.Unbounded_String;
      end record;
      procedure Generate
        (Random : in out CryptoLib.Random.Random_Source; Parent, Signer : Key;
         Node : out Key; Data : out Node_Data; Use_SHA512 : Boolean := False;
         User_ID : String := "Drive node"; Lifetime : Natural := 0);
      --  Invitation signatures use Proton's distinct inviter and member contexts.
      function Invite
        (Random : in out CryptoLib.Random.Random_Source; Owner : Key;
         Passphrase_Message, Recipient_Armor, Email : String;
         Packet, Signature : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;
      function Accept_Invitation
        (Recipient : Key; Inviter_Armor, Email, Packet, Signature : String;
         Acceptance : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;
      procedure New_Content
        (Random : in out CryptoLib.Random.Random_Source; Node : Key; Item : out Content_Key;
         Packet, Signature : out Ada.Strings.Unbounded.Unbounded_String);
      function Sign_Key_List (Item : Key; Data : String) return String;
      function Sign (Item : Key; Data : String) return String;
      --  Public link password messages always use SEIPD v1, even for AEAD-capable keys.
      function Enclose_Link_Password
        (Random : in out CryptoLib.Random.Random_Source; Recipient : Key; Data : String) return String;
      function Enclose
        (Random : in out CryptoLib.Random.Random_Source; Recipient : Key; Data : String) return String;
      function Seal
        (Random : in out CryptoLib.Random.Random_Source; Recipient, Signer : Key; Data : String) return String;
      function Passphrase (Random : in out CryptoLib.Random.Random_Source) return String;
      procedure Share_Material
        (Random : in out CryptoLib.Random.Random_Source; Parent, Node, Owner : Key;
         Name, Passphrase_Message : String; Data : out Node_Data;
         Name_Packet, Passphrase_Packet : out Ada.Strings.Unbounded.Unbounded_String);
      function External_Signature (Owner : Key; Passphrase_Message, Email : String) return String;
      function Link_Password (Random : in out CryptoLib.Random.Random_Source) return String;
      function Password_Packet
        (Random : in out CryptoLib.Random.Random_Source; Owner : Key;
         Passphrase_Message, Derived_Password : String) return String;
      procedure Encrypt_Block
        (Random : in out CryptoLib.Random.Random_Source; Node, Signer : Key; Content : Content_Key;
         Plain : String; Wire, Signature : out Ada.Strings.Unbounded.Unbounded_String);
   end Writer;
private
   type Companion_Key is record
      Public, Fingerprint, Encryption_Key, Subkey_Fingerprint : Octets (1 .. 32) := [others => 0];
      Created : Ada.Streams.Stream_Element_Offset := 0;
      Modes : Preferences;
   end record;
   type Content_Key is limited record
      Value : Octets (1 .. 32) := [others => 0];
      AEAD : Boolean := False;
      Ready : Boolean := False;
   end record;
   type Key is limited record
      Signing_Seed, Public, Scalar : Octets (1 .. 32) := [others => 0];
      Primary_ID : Octets (1 .. 8) := [others => 0];
      Fingerprint : Octets (1 .. 20) := [others => 0];
      Modern : Companion_Key;
      Is_V6 : Boolean := False;
      Verification_Only : Boolean := False;
      Ready : Boolean := False;
   end record;
end Proton_Drive.OpenPGP;
