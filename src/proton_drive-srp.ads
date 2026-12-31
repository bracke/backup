with CryptoLib.Random;

--  Proton's version 3/4 password authentication. No provider descriptor,
--  shared session secret, or account password is part of the proof record.
package Proton_Drive.SRP is
   subtype Encoded_Value is String (1 .. 344);
   type Proofs is private;

   function Generate
     (Version : Natural;
      Password, Salt, Signed_Modulus, Server_Ephemeral : String;
      Random : in out CryptoLib.Random.Random_Source;
      Result : out Proofs) return Boolean;

   function Client_Ephemeral (Item : Proofs) return Encoded_Value;
   function Client_Proof (Item : Proofs) return Encoded_Value;
   function Accept_Server (Item : Proofs; Proof : String) return Boolean;

   --  Returns an empty string on unsupported password or malformed salt.
   function Key_Password (Password, Encoded_Salt : String) return String;
   function Verifier (Password, Salt, Signed_Modulus : String) return String;
private
   type Proofs is record
      Public, Client, Server : Encoded_Value := [others => ' '];
      Valid : Boolean := False;
   end record;
end Proton_Drive.SRP;
