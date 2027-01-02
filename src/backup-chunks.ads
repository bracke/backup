with Ada.Containers.Vectors;
with Interfaces;

--  Splits files into blocks at places that their content determines, so that
--  an insertion or a deletion changes only the blocks around it.
package Backup.Chunks is
   subtype Digest is String (1 .. 64);
   --  SHA-256 in lower case.

   type Chunk is record
      Length : Interfaces.Unsigned_64 := 0;
      SHA256 : Digest := [others => '0'];
   end record;

   package Chunk_Vectors is new Ada.Containers.Vectors
     (Index_Type   => Positive,
      Element_Type => Chunk);

   --  Blocks have these sizes, except that the last one of a file may be smaller.
   --  Changing these or the splitting rule means that new archives share no
   --  blocks with older ones, but stays readable.
   Smallest_Chunk : constant := 32 * 1_024;
   Largest_Chunk  : constant := 512 * 1_024;

   --  Smaller files are not worth splitting.
   Smallest_File  : constant := 256 * 1_024;

   type File_Content is record
      Crc32  : Interfaces.Unsigned_32 := 0;
      Size   : Interfaces.Unsigned_64 := 0;
      SHA256 : Digest := [others => '0'];
      Chunks : Chunk_Vectors.Vector;
   end record;

   --  Read the whole file once. False if it cannot be read.
   function Read_File (Path : String; Content : out File_Content) return Boolean;

   --  A block of a file and where it starts.
   type Placed_Chunk is record
      Offset : Interfaces.Unsigned_64 := 0;
      Block  : Chunk;
   end record;

   package Placed_Chunk_Vectors is new Ada.Containers.Vectors
     (Index_Type   => Positive,
      Element_Type => Placed_Chunk);

   type Copy_Status is (Copied, Source_Changed, Copy_Failed);

   --  Write the given blocks of Source to Target, one after the other.
   --  Source_Changed if one of them no longer has its content.
   function Copy_Chunks
     (Source : String;
      Target : String;
      Wanted : Placed_Chunk_Vectors.Vector) return Copy_Status;

end Backup.Chunks;
