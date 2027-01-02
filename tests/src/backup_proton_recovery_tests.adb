with Ada.Command_Line;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Http_Client.Crypto;
with Project_Tools.Files;
with Project_Tools.Processes;
with Proton_Drive.Multipart;

procedure Backup_Proton_Recovery_Tests is
   package FS renames Ada.Directories;
   package IO renames Ada.Streams.Stream_IO;
   package Cmd renames Ada.Command_Line;
   package M renames Proton_Drive.Multipart;
   package P renames Project_Tools.Processes;
   package Files renames Project_Tools.Files;
   use type Proton_Drive.SDK_Status, FS.File_Size;

   --  Each process writes only inside a fresh test directory. The source
   --  is shared by hard link so a file size limit affects assembly alone.
   procedure Child (Mode : String) is
      Message : Ada.Strings.Unbounded.Unbounded_String;
      Hash : constant String := Http_Client.Crypto.Digest_File_SHA256_Hex ("source");
      Last : Natural := 0;
      function Fetch (Leaf, Output : String; Limit : FS.File_Size) return Proton_Drive.SDK_Status is
      begin
         Last := Last + 1;
         if Leaf = M.Marker then
            pragma Assert (Last = 1 and then Limit = 70);
            Files.Write_Raw_File (Output, Hash & (if Mode = "after-copy" then " 2" else " 1"));
            if Mode = "marker" then
               GNAT.OS_Lib.OS_Exit (37);
            end if;
         elsif Last = 2 then
            pragma Assert (Leaf = M.Part_Name (Hash, 1) and then Limit = M.Part_Size);
            pragma Assert (Hostkit.Fs.Create_Hard_Link ("source", Output));
            if Mode = "before-copy" then
               GNAT.OS_Lib.OS_Exit (37);
            end if;
         else
            pragma Assert (Mode = "after-copy" and then Leaf = M.Part_Name (Hash, 2));
            GNAT.OS_Lib.OS_Exit (37);
         end if;
         return Proton_Drive.SDK_Ok;
      end Fetch;

      Status : Proton_Drive.SDK_Status;
   begin
      pragma Assert (FS.Size ("source") = M.Part_Size);
      FS.Create_Directory (Mode);
      Status := M.Restore (Mode & "/result", Fetch'Access, Message);
      if Mode = "limit" then
         pragma Assert (Last = 2 and then Status = Proton_Drive.SDK_Invalid_Config);
      else
         pragma Assert (Mode = "fresh" and then Last = 2 and then Status = Proton_Drive.SDK_Ok);
      end if;
   end Child;

   procedure Parent is
      Dir : constant String := Hostkit.Fs.Create_Temporary_Directory ("backup-proton-recovery-");
      Program : constant String := FS.Full_Name (Cmd.Command_Name);
      Source : constant String := Dir & "/source";
      File : IO.File_Type;
      Block : constant Ada.Streams.Stream_Element_Array (1 .. 65_536) := [others => 7];

      procedure Check (Mode : String) is
         Target : constant String := Dir & "/" & Mode & "/result";
         Chunk : constant String := Target & ".proton-chunk";
         Temp : constant String := Target & ".proton-assembly";
         Args : P.Argument_Vectors.Vector;
         Status : Integer;
      begin
         if Mode = "limit" then
            Args := P.Split_Arguments ("--ignore-signal=XFSZ /usr/bin/prlimit --fsize=65536:65536 --");
            Args.Append (P.Argument (Program));
         end if;
         Args.Append (P.Argument (Mode));
         Status := P.Run_Status ("multipart " & Mode, Dir, (if Mode = "limit" then "/usr/bin/env" else Program), Args);
         pragma Assert (Status = (if Mode in "fresh" | "limit" then 0 else 37));
         pragma Assert (FS.Exists (Target) = (Mode = "fresh"));
         pragma Assert (FS.Exists (Chunk) = (Mode in "marker" | "before-copy"));
         pragma Assert (FS.Exists (Temp) = (Mode in "before-copy" | "after-copy"));
         if Mode = "after-copy" then
            pragma Assert (FS.Size (Temp) = M.Part_Size);
         elsif Mode = "fresh" then
            pragma Assert (Http_Client.Crypto.Digest_File_SHA256_Hex (Target)
                           = Http_Client.Crypto.Digest_File_SHA256_Hex (Source));
         end if;
      end Check;
   begin
      pragma Assert (Dir /= "");
      IO.Create (File, IO.Out_File, Source);
      for I in 1 .. M.Part_Size / Block'Length loop
         IO.Write (File, Block);
      end loop;
      IO.Close (File);
      Check ("marker");
      Check ("before-copy");
      Check ("after-copy");
      if Ada.Environment_Variables.Value ("BACKUP_TEST_PROTON_FILE_LIMIT", "") = "1" then
         Check ("limit");
      end if;
      Check ("fresh");
      Files.Delete_Tree (Dir);
      Ada.Text_IO.Put_Line ("Proton multipart process recovery tests passed");
   exception
      when others =>
         if IO.Is_Open (File) then
            IO.Close (File);
         end if;
         if Dir /= "" and then FS.Exists (Dir) then
            Files.Delete_Tree (Dir);
         end if;
         raise;
   end Parent;
begin
   --  The checks compare the English messages of the programs they start.
   Ada.Environment_Variables.Set ("LC_ALL", "C");
   if Cmd.Argument_Count = 0 then
      Parent;
   elsif Cmd.Argument_Count = 1 and then Cmd.Argument (1) in "marker" | "before-copy" | "after-copy" | "limit" | "fresh"
   then
      Child (Cmd.Argument (1));
   else
      raise Constraint_Error;
   end if;
end Backup_Proton_Recovery_Tests;
