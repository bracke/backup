with Ada.Strings.Unbounded;
with Hostkit;

--  Runs backup in the background, so that the window keeps answering.
package Backup.Desktop_Commands is
   subtype UString is Ada.Strings.Unbounded.Unbounded_String;

   --  Each lane runs one command at a time: the recorded status and the pause
   --  state, or the long work.
   type Lane is (Status_Lane, Work_Lane);

   type Result is record
      Success   : Boolean := False;
      Timed_Out : Boolean := False;
      --  What it printed. Only the end, if that was a lot.
      Output    : UString;
   end record;

   --  Start Program. Input is its standard input. Nothing happens if the lane
   --  is Busy. Timeout_Ms 0 waits for as long as it takes.
   procedure Start
     (On         : Lane;
      Program    : String;
      Arguments  : Hostkit.String_Vectors.Vector;
      Input      : String := "";
      Timeout_Ms : Natural := 0);

   --  Whether a command runs or its result was not taken yet.
   function Busy (On : Lane) return Boolean;

   --  Take the result of a finished command.
   procedure Take (On : Lane; Item : out Result; Found : out Boolean);

   Output_Limit : constant := 262_144;
end Backup.Desktop_Commands;
