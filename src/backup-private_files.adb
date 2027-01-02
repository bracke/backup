with Ada.Directories;
with Hostkit.Descriptors;
with Hostkit.Fs;
with Hostkit.Private_Paths;

package body Backup.Private_Files is
   package Paths renames Hostkit.Private_Paths;
   use type Ada.Directories.File_Kind;
   use type Paths.Create_Outcome;

   function Reserve (Path : String) return Boolean is
      File   : Hostkit.Descriptors.Descriptor;
      Result : Paths.Create_Outcome := Paths.Create_File (Path, File);
   begin
      if Result = Paths.Already_Exists
        and then (Hostkit.Fs.Is_Link (Path) or else Ada.Directories.Kind (Path) = Ada.Directories.Ordinary_File)
        and then Hostkit.Fs.Delete_File (Path)
      then
         Result := Paths.Create_File (Path, File);
      end if;
      if Result = Paths.Created then
         Hostkit.Descriptors.Close (File);
      end if;
      return Result = Paths.Created;
   end Reserve;

   function Work_Folder (Output : String) return String is
   begin
      if Ada.Directories.Exists (Output)
        and then Ada.Directories.Kind (Output) /= Ada.Directories.Ordinary_File
      then
         return Hostkit.Fs.Create_Temporary_Directory ("backup-member");
      end if;
      for Number in Natural range 0 .. 10_000 loop
         declare
            Image  : constant String := Number'Image;
            Folder : constant String := Output & Folder_Suffix & Image (Image'First + 1 .. Image'Last);
         begin
            case Paths.Create_Directory (Folder) is
               when Paths.Created => return Folder;
               when Paths.Already_Exists => null;
               when Paths.Create_Error => return "";
            end case;
         end;
      end loop;
      return "";
   end Work_Folder;
end Backup.Private_Files;
