--  Read a single application credential for the current desktop user.
package Backup.Keyring is
   Unavailable : exception;
   function Lookup (Service, User : String) return String;
end Backup.Keyring;
