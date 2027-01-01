with Ada.Text_IO;
with GNAT.OS_Lib;

with Hostkit.Fs;
with Hostkit.Private_Paths;

package body Backup.Platform is
   use Ada.Strings.Unbounded;
   use type Interfaces.Unsigned_32;

   function Prompt_Password return String is
      Line : String (1 .. 1024);
      Last : Natural := 0;
   begin
      Ada.Text_IO.Put ("backup password: ");
      Ada.Text_IO.Get_Line (Line, Last);
      return Line (Line'First .. Last);
   exception
      when others =>
         return "";
   end Prompt_Password;

   function Read_Link_Target
     (Path   : String;
      Target : out Unbounded_String)
      return Boolean
   is
   begin
      --  Read the reparse point's target via hostkit, rather than the old stub that
      --  always failed and made the scanner treat every Windows link as broken.
      return Hostkit.Fs.Read_Link_Target (Path, Target);
   end Read_Link_Target;

   function Create_Symlink
     (Target : String;
      Link   : String)
      return Boolean
   is
   begin
      --  Delegate to hostkit's CreateSymbolicLinkW (with the allow-unprivileged flag)
      --  rather than spawning "cmd.exe /C mklink", which needs elevation, is brittle to
      --  quote, and failed restore on the CI runner. Hostkit picks the directory-vs-file
      --  flag from the target itself.
      return Hostkit.Fs.Create_Link (Target, Link);
   end Create_Symlink;

   procedure Owner_Ids
     (Path    : String;
      Present : out Boolean;
      UID     : out Interfaces.Unsigned_32;
      GID     : out Interfaces.Unsigned_32)
   is
      pragma Unreferenced (Path);
   begin
      Present := False;
      UID := 0;
      GID := 0;
   end Owner_Ids;

   procedure Apply_Owner
     (Path : String;
      UID  : Interfaces.Unsigned_32;
      GID  : Interfaces.Unsigned_32)
   is
      pragma Unreferenced (Path, UID, GID);
   begin
      null;
   end Apply_Owner;

   function Set_Permissions
     (Path : String;
      Mode : Interfaces.Unsigned_32)
      return Boolean
   is
   begin
      --  Made private by Hostkit, the owner included: what an elevated process
      --  makes belongs to Administrators, which no access list changes, and
      --  Hostkit.Metadata.Private_To_Current_User then calls it not private.
      if Mode = 8#600# then
         declare
            use type GNAT.OS_Lib.File_Descriptor;
            File : constant GNAT.OS_Lib.File_Descriptor := GNAT.OS_Lib.Open_Read (Path, GNAT.OS_Lib.Binary);
            Done : Boolean;
         begin
            if File = GNAT.OS_Lib.Invalid_FD then
               return False;
            end if;
            Done := Hostkit.Private_Paths.Restrict_Open_File (Integer (File));
            GNAT.OS_Lib.Close (File);
            return Done;
         end;
      --  A folder of the user's own: what is made in it takes the same access.
      --  Ensure_Directory would make a missing one, which is no permission set.
      elsif Mode = 8#700# then
         return GNAT.OS_Lib.Is_Directory (Path) and then Hostkit.Private_Paths.Ensure_Directory (Path);
      end if;
      return False;
   exception
      when others =>
         return False;
   end Set_Permissions;

   procedure Apply_Mode
     (Path : String;
      Mode : Interfaces.Unsigned_32)
   is
      pragma Unreferenced (Path, Mode);
   begin
      null;
   end Apply_Mode;

   function Xattr_Blob (Path : String) return Unbounded_String is
      pragma Unreferenced (Path);
   begin
      return Null_Unbounded_String;
   end Xattr_Blob;

   function Set_Xattr
     (Path  : String;
      Name  : String;
      Value : String)
      return Boolean
   is
      pragma Unreferenced (Path, Name, Value);
   begin
      return False;
   end Set_Xattr;

   function Get_Xattr
     (Path : String;
      Name : String)
      return String
   is
      pragma Unreferenced (Path, Name);
   begin
      return "";
   end Get_Xattr;
end Backup.Platform;
