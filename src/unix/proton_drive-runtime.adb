with Interfaces.C;
package body Proton_Drive.Runtime is
   use System;
   package C renames Interfaces.C;
   function Open (Path : C.char_array; Flags : C.int) return Address
     with Import, Convention => C, External_Name => "dlopen";
   function Find (Handle : Address; Name : C.char_array) return Address
     with Import, Convention => C, External_Name => "dlsym";

   --  Never search the working directory or a user-supplied path.
   function Load (Module : Library) return Address is
      function Try (Base : String) return Address is
         Handle : Address;
      begin
         if Module = Fido then
            return Open (C.To_C (Base & "libfido2.so.1"), 2);
         end if;
         Handle := Open (C.To_C (Base & "libsodium.so.26"), 2);
         return (if Handle /= Null_Address then Handle else Open (C.To_C (Base & "libsodium.so.23"), 2));
      end Try;
      Handle : Address := Try ("/usr/lib/");
   begin
      if Handle = Null_Address then
         Handle := Try ("/usr/lib/x86_64-linux-gnu/");
      end if;
      if Handle = Null_Address then
         Handle := Try ("/usr/lib/aarch64-linux-gnu/");
      end if;
      if Handle = Null_Address then
         Handle := Try ("/usr/lib64/");
      end if;
      if Handle = Null_Address then
         declare
            File : constant String := (if Module = Fido then "libfido2.1.dylib" else "libsodium.dylib");
         begin
            Handle := Open (C.To_C ("/opt/homebrew/lib/" & File), 2);
            if Handle = Null_Address then
               Handle := Open (C.To_C ("/usr/local/lib/" & File), 2);
            end if;
         end;
      end if;
      return Handle;
   end Load;

   type Handle_Table is array (Library) of Address;
   protected Modules is
      procedure Resolve (Module : Library; Name : String; Result : out Address);
   private
      Handles : Handle_Table := [others => Null_Address];
   end Modules;
   protected body Modules is
      procedure Resolve (Module : Library; Name : String; Result : out Address) is
      begin
         if Handles (Module) = Null_Address then
            Handles (Module) := Load (Module);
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
