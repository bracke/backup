with Ada.Containers.Vectors;
with Ada.Streams;
with Ada.Strings.Unbounded;
with Interfaces;

private with Ada.Finalization;
private with Ada.Streams.Stream_IO;

--  Random access to a ZIP archive of any size through a small window. The
--  parts of a split archive read as one image.
package Backup.Zip_Images is
   use type Ada.Streams.Stream_Element_Offset;
   use type Interfaces.Unsigned_64;

   package Disk_Start_Vectors is new Ada.Containers.Vectors
     (Index_Type   => Natural,
      Element_Type => Interfaces.Unsigned_64);

   --  Archive bytes, numbered from 1. Archive (Pos) reads one of them and
   --  raises Constraint_Error outside the image.
   type Image is tagged limited private
     with Constant_Indexing => Byte_At;

   procedure Open
     (Archive      : in out Image;
      Archive_Path : String;
      Disk_Starts  : out Disk_Start_Vectors.Vector;
      Diagnostic   : out Ada.Strings.Unbounded.Unbounded_String;
      Ok           : out Boolean);

   function Last (Archive : Image) return Ada.Streams.Stream_Element_Offset;

   function Byte_At
     (Archive : Image;
      Pos     : Ada.Streams.Stream_Element_Offset) return Ada.Streams.Stream_Element;

   --  Fill Target with the bytes from First on.
   procedure Read
     (Archive : Image;
      First   : Ada.Streams.Stream_Element_Offset;
      Target  : out Ada.Streams.Stream_Element_Array);

   function U16_At
     (Archive : Image;
      Pos     : Ada.Streams.Stream_Element_Offset) return Interfaces.Unsigned_16;

   function U32_At
     (Archive : Image;
      Pos     : Ada.Streams.Stream_Element_Offset) return Interfaces.Unsigned_32;

   function U64_At
     (Archive : Image;
      Pos     : Ada.Streams.Stream_Element_Offset) return Interfaces.Unsigned_64;

   --  Whether Count bytes from Offset on lie inside the image.
   function Fits
     (Archive : Image;
      Offset  : Interfaces.Unsigned_64;
      Count   : Interfaces.Unsigned_64) return Boolean;

private
   Window_Size : constant := 65_536;

   type Part is record
      Path  : Ada.Strings.Unbounded.Unbounded_String;
      First : Ada.Streams.Stream_Element_Offset := 1;
      Last  : Ada.Streams.Stream_Element_Offset := 0;
   end record;

   package Part_Vectors is new Ada.Containers.Vectors (Positive, Part);

   --  Behind an access value so that reading, which moves the window, works on
   --  a constant image.
   type State is limited record
      Parts        : Part_Vectors.Vector;
      Last         : Ada.Streams.Stream_Element_Offset := 0;
      File         : Ada.Streams.Stream_IO.File_Type;
      Open_Part    : Natural := 0;
      Window       : Ada.Streams.Stream_Element_Array (1 .. Window_Size);
      Window_First : Ada.Streams.Stream_Element_Offset := 1;
      Window_Last  : Ada.Streams.Stream_Element_Offset := 0;
   end record;
   type State_Access is access State;

   type Image is new Ada.Finalization.Limited_Controlled with record
      Data : State_Access;
   end record;

   overriding procedure Finalize (Archive : in out Image);
end Backup.Zip_Images;
