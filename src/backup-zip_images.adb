with Ada.Directories;
with Ada.Unchecked_Deallocation;

package body Backup.Zip_Images is
   use Ada.Streams;
   use Ada.Streams.Stream_IO;
   use Ada.Strings.Unbounded;
   use Interfaces;

   function Lower (Text : String) return String is
      Result : String := Text;
   begin
      for Ch of Result loop
         if Ch in 'A' .. 'Z' then
            Ch := Character'Val
              (Character'Pos (Ch) - Character'Pos ('A') + Character'Pos ('a'));
         end if;
      end loop;
      return Result;
   end Lower;

   function Is_Zip_Path (Path : String) return Boolean is
      L : constant String := Lower (Path);
   begin
      return L'Length >= 4 and then L (L'Last - 3 .. L'Last) = ".zip";
   end Is_Zip_Path;

   function Decimal_No_Space (Value : Positive) return String is
      Image : constant String := Positive'Image (Value);
   begin
      return Image (Image'First + 1 .. Image'Last);
   end Decimal_No_Space;

   function Split_Part_Path (Base : String; Number : Positive) return String is
      Num_Text : constant String := Decimal_No_Space (Number);
   begin
      if Number < 10 then
         return Base & ".z0" & Num_Text;
      elsif Number < 100 then
         return Base & ".z" & Num_Text;
      else
         return Base & ".z" & Num_Text;
      end if;
   end Split_Part_Path;

   procedure Close_Part (Data : in out State) is
   begin
      if Is_Open (Data.File) then
         Close (Data.File);
      end if;
      Data.Open_Part := 0;
   exception
      when Ada.Streams.Stream_IO.Status_Error | Ada.Streams.Stream_IO.Device_Error =>
         Data.Open_Part := 0;
   end Close_Part;

   overriding procedure Finalize (Archive : in out Image) is
      procedure Free is new Ada.Unchecked_Deallocation (State, State_Access);
   begin
      if Archive.Data /= null then
         Close_Part (Archive.Data.all);
         Free (Archive.Data);
      end if;
   end Finalize;

   procedure Open
     (Archive      : in out Image;
      Archive_Path : String;
      Disk_Starts  : out Disk_Start_Vectors.Vector;
      Diagnostic   : out Unbounded_String;
      Ok           : out Boolean)
   is
      Base  : constant String :=
        (if Is_Zip_Path (Archive_Path) then
            Archive_Path (Archive_Path'First .. Archive_Path'Last - 4)
         else
            Archive_Path);

      procedure Add (Path : String) is
         Data : State renames Archive.Data.all;
         Size : Stream_Element_Offset;
      begin
         Ok := False;
         Close_Part (Data);
         Open (Data.File, In_File, Path, Form => "shared=no");
         Size := Stream_Element_Offset (Ada.Streams.Stream_IO.Size (Data.File));
         if Stream_Element_Offset'Last - Data.Last - 1 < Size then
            Diagnostic := To_Unbounded_String ("split ZIP archive is too large to read");
            return;
         end if;
         Disk_Starts.Append (Unsigned_64 (Data.Last) + 1);
         Data.Parts.Append
           (Part'(Path  => To_Unbounded_String (Path),
                  First => Data.Last + 1,
                  Last  => Data.Last + Size));
         Data.Last := Data.Last + Size;
         Data.Open_Part := Data.Parts.Last_Index;
         Ok := True;
      exception
         when others =>
            Diagnostic := To_Unbounded_String ("archive part could not be opened: " & Path);
      end Add;
   begin
      Finalize (Archive);
      Archive.Data := new State;
      Diagnostic := Null_Unbounded_String;
      Disk_Starts.Clear;

      if Is_Zip_Path (Archive_Path) then
         for Number in Positive loop
            exit when not Ada.Directories.Exists (Split_Part_Path (Base, Number));
            Add (Split_Part_Path (Base, Number));
            if not Ok then
               return;
            end if;
         end loop;
      end if;
      Add (Archive_Path);
   end Open;

   function Last (Archive : Image) return Stream_Element_Offset is
     (if Archive.Data = null then 0 else Archive.Data.Last);

   --  Move the window to start at Pos.
   procedure Fill (Data : in out State; Pos : Stream_Element_Offset) is
      Number : Positive := 1;
      Stop   : Stream_Element_Offset;
   begin
      if Pos not in 1 .. Data.Last then
         raise Constraint_Error with "position outside the archive";
      end if;
      while Pos > Data.Parts (Number).Last loop
         Number := Number + 1;
      end loop;
      Data.Window_Last := 0;
      if Data.Open_Part /= Number then
         Close_Part (Data);
         Open (Data.File, In_File, To_String (Data.Parts (Number).Path), Form => "shared=no");
         Data.Open_Part := Number;
      end if;
      Set_Index (Data.File, Positive_Count (Pos - Data.Parts (Number).First + 1));
      Read (Data.File, Data.Window, Stop);
      if Stop < Data.Window'First then
         raise Ada.Streams.Stream_IO.End_Error with "archive became shorter while it was read";
      end if;
      Data.Window_First := Pos;
      Data.Window_Last := Stream_Element_Offset'Min
        (Pos + Stop - Data.Window'First, Data.Parts (Number).Last);
   end Fill;

   function Byte_At
     (Archive : Image;
      Pos     : Stream_Element_Offset) return Stream_Element
   is
      Data : State renames Archive.Data.all;
   begin
      if Pos not in Data.Window_First .. Data.Window_Last then
         Fill (Data, Pos);
      end if;
      return Data.Window (Data.Window'First + Pos - Data.Window_First);
   end Byte_At;

   procedure Read
     (Archive : Image;
      First   : Stream_Element_Offset;
      Target  : out Stream_Element_Array)
   is
      Data  : State renames Archive.Data.all;
      Pos   : Stream_Element_Offset := First;
      Next  : Stream_Element_Offset := Target'First;
      Count : Stream_Element_Offset;
      From  : Stream_Element_Offset;
   begin
      while Next <= Target'Last loop
         if Pos not in Data.Window_First .. Data.Window_Last then
            Fill (Data, Pos);
         end if;
         Count := Stream_Element_Offset'Min
           (Target'Last - Next + 1, Data.Window_Last - Pos + 1);
         From := Data.Window'First + Pos - Data.Window_First;
         Target (Next .. Next + Count - 1) := Data.Window (From .. From + Count - 1);
         Next := Next + Count;
         Pos := Pos + Count;
      end loop;
   end Read;

   function U16_At
     (Archive : Image;
      Pos     : Stream_Element_Offset) return Unsigned_16
   is (Unsigned_16 (Byte_At (Archive, Pos))
       or Shift_Left (Unsigned_16 (Byte_At (Archive, Pos + 1)), 8));

   function U32_At
     (Archive : Image;
      Pos     : Stream_Element_Offset) return Unsigned_32
   is (Unsigned_32 (U16_At (Archive, Pos))
       or Shift_Left (Unsigned_32 (U16_At (Archive, Pos + 2)), 16));

   function U64_At
     (Archive : Image;
      Pos     : Stream_Element_Offset) return Unsigned_64
   is (Unsigned_64 (U32_At (Archive, Pos))
       or Shift_Left (Unsigned_64 (U32_At (Archive, Pos + 4)), 32));

   function Fits
     (Archive : Image;
      Offset  : Unsigned_64;
      Count   : Unsigned_64) return Boolean
   is
      Last_Index : constant Unsigned_64 := Unsigned_64 (Last (Archive));
   begin
      if Offset = 0 then
         return False;
      elsif Count = 0 then
         return Offset <= Last_Index + 1;
      else
         return Offset <= Last_Index and then Count - 1 <= Last_Index - Offset;
      end if;
   end Fits;
end Backup.Zip_Images;
