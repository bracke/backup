with Ada.Strings.UTF_Encoding.Wide_Strings;
with CryptoLib.Secure_Wipe;
with Interfaces.C;
with System;

package body Backup.Keyring is
   pragma Linker_Options ("-ladvapi32");
   package UTF renames Ada.Strings.UTF_Encoding.Wide_Strings;
   subtype DWORD is Interfaces.Unsigned_32;
   use type DWORD;
   use type Interfaces.C.int;
   use type System.Address;

   --  CREDENTIALW through CredentialBlob. FILETIME contains two DWORDs.
   type Credential is record
      Flags, Kind : DWORD;
      Target, Comment : System.Address;
      Low, High, Size : DWORD;
      Blob : System.Address;
   end record with Convention => C;
   type Reference is access all Credential with Convention => C;

   function Read (Name : System.Address; Kind, Flags : DWORD; Result : access Reference)
                  return Interfaces.C.int
     with Import, Convention => Stdcall, External_Name => "CredReadW";
   procedure Free (Item : Reference)
     with Import, Convention => Stdcall, External_Name => "CredFree";

   function Lookup (Service, User : String) return String is
      Target : constant Wide_String := UTF.Decode (Service & "/" & User) & Wide_Character'Val (0);
      Item : aliased Reference;
      procedure Release is
      begin
         if Item /= null then
            if Item.Blob /= System.Null_Address and then Item.Size in 1 .. 2_560 then
               CryptoLib.Secure_Wipe.Wipe (Item.Blob, Natural (Item.Size));
            end if;
            Free (Item);
            Item := null;
         end if;
      end Release;
   begin
      if Read (Target'Address, 1, 0, Item'Access) = 0 then
         Item := null;
         raise Unavailable;
      end if;
      if Item = null
        or else Item.Blob = System.Null_Address or else Item.Size not in 2 .. 2_046 or else Item.Size mod 2 /= 0
      then
         raise Unavailable;
      end if;
      declare
         Text : Wide_String (1 .. Natural (Item.Size / 2)) with Import, Address => Item.Blob;
         Value : String := UTF.Encode (Text);
      begin
         Release;
         if Value'Length not in 1 .. 1_023 or else (for some C of Value => C in ASCII.NUL | ASCII.LF | ASCII.CR) then
            raise Unavailable;
         end if;
         return Secret : constant String := Value do
            CryptoLib.Secure_Wipe.Wipe (Value'Address, Value'Length);
         end return;
      exception
         when others =>
            CryptoLib.Secure_Wipe.Wipe (Value'Address, Value'Length);
            raise;
      end;
   exception
      when others =>
         Release;
         raise Unavailable;
   end Lookup;
end Backup.Keyring;
