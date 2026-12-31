with Ada.Strings.Unbounded;
with Backup.Remote;

--  Adapter for Proton's official SDK executable. Credentials stay in the
--  CLI's OS secret store. No password, key or token crosses this interface.
package Backup.Proton_CLI is
   use Ada.Strings.Unbounded;
   use Backup.Remote;

   function Login (Diagnostic : out Unbounded_String) return Boolean;
   function Available (Diagnostic : out Unbounded_String) return Boolean;

   type Operation is (Upload, Download, Trash);
   function Transfer
     (Action     : Operation;
      Folder     : String;
      Name       : String;
      Local      : String;
      Options    : Remote_Options;
      Diagnostic : out Unbounded_String;
      Retried    : access Natural := null) return Remote_Status;
end Backup.Proton_CLI;
