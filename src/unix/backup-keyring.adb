with CryptoLib.Secure_Wipe;
with GNAT.OS_Lib;
with Project_Tools.Processes;

package body Backup.Keyring is
   function Lookup (Service, User : String) return String is
      package P renames Project_Tools.Processes;
      use P;
      Mac : constant Boolean := GNAT.OS_Lib.Is_Executable_File ("/usr/bin/security");
      Program : constant String := (if Mac then "/usr/bin/security" else "/usr/bin/secret-tool");
      Args : P.Argument_Vectors.Vector;
      Status : aliased Integer;
   begin
      if not GNAT.OS_Lib.Is_Executable_File (Program) then
         raise Unavailable;
      end if;
      Args := (if Mac then Arguments ([Argument ("find-generic-password"), Argument ("-w"),
                                       Argument ("-a"), Argument (User), Argument ("-s"), Argument (Service)])
               else Arguments ([Argument ("lookup"), Argument ("account"), Argument (User),
                                Argument ("service"), Argument (Service)]));
      declare
         Value : String := P.Command_Output (Program, Args, Status => Status'Access);
         Last : Natural := Value'Last;
      begin
         if Last >= Value'First and then Value (Last) = ASCII.LF then
            Last := Last - 1;
         end if;
         if Status /= 0 or else Last - Value'First + 1 not in 1 .. 1_023
           or else (for some C of Value (Value'First .. Last) => C in ASCII.NUL | ASCII.LF | ASCII.CR)
         then
            raise Unavailable;
         end if;
         return Secret : constant String := Value (Value'First .. Last) do
            CryptoLib.Secure_Wipe.Wipe (Value'Address, Value'Length);
         end return;
      exception
         when others =>
            CryptoLib.Secure_Wipe.Wipe (Value'Address, Value'Length);
            raise;
      end;
   end Lookup;
end Backup.Keyring;
