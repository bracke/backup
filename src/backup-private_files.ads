--  Temporary files that hold unencrypted content of a backup.
package Backup.Private_Files is
   --  Create Path as an empty file that only the current user can open, in place
   --  of a file that is there. Opening it with Create afterwards keeps the access.
   function Reserve (Path : String) return Boolean;

   --  Create a folder of the current user for temporary files that belong to the
   --  archive Output: beside it, or with the system's temporary files if Output
   --  is a device. Returns "" on failure.
   function Work_Folder (Output : String) return String;

   --  Work folders beside an archive are named after it, with this and a number.
   Folder_Suffix : constant String := ".member.";
end Backup.Private_Files;
