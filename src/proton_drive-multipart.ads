with Ada.Directories;

package Proton_Drive.Multipart is
   Part_Size : constant := 32 * 1024 * 1024;
   Marker : constant String := "backup-parts-v1";
   function Part_Name (Hash : String; Number : Positive) return String;

   --  Fetch one authenticated child at a time into a private workspace.
   function Restore
     (Destination : String;
      Fetch : not null access function
        (Leaf, Output : String; Limit : Ada.Directories.File_Size) return SDK_Status;
      Diagnostic : in out Ada.Strings.Unbounded.Unbounded_String) return SDK_Status;
end Proton_Drive.Multipart;
