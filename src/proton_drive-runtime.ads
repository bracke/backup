with System;
private package Proton_Drive.Runtime is
   type Library is (Fido, Sodium);
   Unavailable : exception;
   function Symbol (Module : Library; Name : String) return System.Address;
end Proton_Drive.Runtime;
