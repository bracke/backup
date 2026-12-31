with Interfaces.C;
package body Proton_Drive.Runtime is
   use System;
   package C renames Interfaces.C;
   function Load (Path : C.char_array; File : Address; Flags : C.unsigned) return Address
     with Import, Convention => Stdcall, External_Name => "LoadLibraryExA";
   function Find (Handle : Address; Name : C.char_array) return Address
     with Import, Convention => Stdcall, External_Name => "GetProcAddress";
   type Handle_Table is array (Library) of Address;
   protected Modules is
      procedure Resolve (Module : Library; Name : String; Result : out Address);
   private
      Handles : Handle_Table := [others => Null_Address];
   end Modules;
   protected body Modules is
      procedure Resolve (Module : Library; Name : String; Result : out Address) is
         File : constant String := (if Module = Fido then "fido2.dll" else "libsodium.dll");
      begin
         if Handles (Module) = Null_Address then
            Handles (Module) := Load (C.To_C (File), Null_Address, 16#800#);
         end if;
         if Handles (Module) = Null_Address then
            raise Unavailable;
         end if;
         Result := Find (Handles (Module), C.To_C (Name));
      end Resolve;
   end Modules;

   function Symbol (Module : Library; Name : String) return Address is
      Result : Address;
   begin
      Modules.Resolve (Module, Name, Result);
      if Result = Null_Address then
         raise Unavailable;
      end if;
      return Result;
   end Symbol;
end Proton_Drive.Runtime;
