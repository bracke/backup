with Ada.Directories;
with Ada.Exceptions;
with Ada.Streams.Stream_IO;
with Hostkit.Fs;
with Hostkit.Process;
with Project_Tools.Files;

package body Backup.Desktop_Commands is
   use Ada.Strings.Unbounded;

   type Command is record
      Program    : UString;
      Arguments  : Hostkit.String_Vectors.Vector;
      Input      : UString;
      Timeout_Ms : Natural := 0;
   end record;

   type Stage is (Idle, Running, Finished);

   protected type Slot is
      procedure Reserve (Accepted : out Boolean);
      procedure Finish (Item : Result);
      procedure Take (Item : out Result; Found : out Boolean);
      function Is_Busy return Boolean;
   private
      State   : Stage := Idle;
      Outcome : Result;
   end Slot;

   protected body Slot is
      procedure Reserve (Accepted : out Boolean) is
      begin
         Accepted := State = Idle;
         if Accepted then
            State := Running;
         end if;
      end Reserve;

      procedure Finish (Item : Result) is
      begin
         Outcome := Item;
         State := Finished;
      end Finish;

      procedure Take (Item : out Result; Found : out Boolean) is
      begin
         Found := State = Finished;
         if Found then
            Item := Outcome;
            State := Idle;
         else
            Item := (others => <>);
         end if;
      end Take;

      function Is_Busy return Boolean is (State /= Idle);
   end Slot;

   Slots : array (Lane) of Slot;

   --  The end of a file, with a note if something is left out.
   function Tail (Path : String) return String is
      use Ada.Streams;
      package SIO renames Ada.Streams.Stream_IO;
      use type SIO.Count;
      File   : SIO.File_Type;
      Length : SIO.Count;
   begin
      if not Ada.Directories.Exists (Path) then
         return "";
      end if;
      SIO.Open (File, SIO.In_File, Path);
      Length := SIO.Count'Min (SIO.Size (File), Output_Limit);
      declare
         Data   : Stream_Element_Array (1 .. Stream_Element_Offset (Length));
         Last   : Stream_Element_Offset := 0;
         Cut    : constant Boolean := SIO.Size (File) > Length;
         Result : Unbounded_String;
      begin
         if Length > 0 then
            SIO.Read (File, Data, Last, SIO.Size (File) - Length + 1);
         end if;
         SIO.Close (File);
         if Cut then
            Append (Result, "Earlier output omitted." & ASCII.LF);
         end if;
         for Item of Data (1 .. Last) loop
            Append (Result, Character'Val (Item));
         end loop;
         return To_String (Result);
      end;
   end Tail;

   function Execute (Item : Command) return Result is
      Folder  : constant String := Hostkit.Fs.Create_Temporary_Directory ("backup-desktop");
      Outcome : Hostkit.Process.Process_Outcome;
      Output  : UString;
   begin
      if Folder = "" then
         return (Output => To_Unbounded_String ("Cannot create a temporary folder."), others => <>);
      end if;
      --  The folder is private: the output names the user's files.
      Project_Tools.Files.Write_Raw_File (Folder & "/in", To_String (Item.Input));
      Outcome := Hostkit.Process.Run_Captured
        (Program     => To_String (Item.Program),
         Arguments   => Item.Arguments,
         Stdin_Path  => Folder & "/in",
         Stdout_Path => Folder & "/out",
         Stderr_Path => Folder & "/err",
         Timeout_Ms  => Item.Timeout_Ms);
      Output := To_Unbounded_String (Tail (Folder & "/out") & Tail (Folder & "/err"));
      Ada.Directories.Delete_Tree (Folder);
      if not Outcome.Started then
         Output := "Cannot start " & Item.Program;
      end if;
      return (Success   => Outcome.Started and then not Outcome.Timed_Out and then Outcome.Exit_Status = 0,
              Timed_Out => Outcome.Timed_Out,
              Output    => Output);
   exception
      when Error : others =>
         if Folder /= "" and then Ada.Directories.Exists (Folder) then
            Ada.Directories.Delete_Tree (Folder);
         end if;
         return (Output => To_Unbounded_String (Ada.Exceptions.Exception_Message (Error)), others => <>);
   end Execute;

   task type Worker (On : Lane) is
      entry Run (Item : Command);
   end Worker;

   task body Worker is
      Work : Command;
   begin
      loop
         select
            accept Run (Item : Command) do
               Work := Item;
            end Run;
         or
            terminate;
         end select;
         Slots (On).Finish (Execute (Work));
      end loop;
   end Worker;

   Status_Worker : Worker (Status_Lane);
   Work_Worker   : Worker (Work_Lane);

   procedure Start
     (On         : Lane;
      Program    : String;
      Arguments  : Hostkit.String_Vectors.Vector;
      Input      : String := "";
      Timeout_Ms : Natural := 0)
   is
      Accepted : Boolean;
      Item     : constant Command :=
        (To_Unbounded_String (Program), Arguments, To_Unbounded_String (Input), Timeout_Ms);
   begin
      Slots (On).Reserve (Accepted);
      if Accepted then
         case On is
            when Status_Lane => Status_Worker.Run (Item);
            when Work_Lane   => Work_Worker.Run (Item);
         end case;
      end if;
   end Start;

   function Busy (On : Lane) return Boolean is (Slots (On).Is_Busy);

   procedure Take (On : Lane; Item : out Result; Found : out Boolean) is
   begin
      Slots (On).Take (Item, Found);
   end Take;

end Backup.Desktop_Commands;
