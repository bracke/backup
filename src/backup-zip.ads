with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;
with Interfaces;

with Backup.Paths;

package Backup.Zip is
   type Compression_Method is
     (Stored,
      Deflated,
      BZip2,
      LZMA,
      Zstd);

   type Write_Result is
     (Write_Ok,
      Write_Unsupported_Entry,
      Write_Unreadable_Source,
      Write_Invalid_Archive_Path,
      Write_Duplicate_Archive_Path,
      Write_Output_Error,
      Write_Compression_Failed,
      Write_Size_Overflow,
      Write_Archive_Name_Too_Long,
      Write_Source_Changed);

   type Source_Kind is
     (Source_File,
      Source_Symlink,
      Source_Generated);

   type Source_Entry is record
      Source_Path  : Backup.Paths.File_System_Path;
      Archive_Path : Backup.Paths.Archive_Path;
      Byte_Size    : Interfaces.Unsigned_64 := 0;
      Method       : Compression_Method := Stored;
      Kind         : Source_Kind := Source_File;
      Generated    : Boolean := False;
      Has_Prepared_Payload  : Boolean := False;
      Prepared_Payload_Path : Ada.Strings.Unbounded.Unbounded_String;
      Prepared_Compressed_Size : Interfaces.Unsigned_64 := 0;
      Content      : Ada.Strings.Unbounded.Unbounded_String;
      --  Archive path of another entry that is the same file on disk.
      Hard_Link    : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   function Method_Number
     (Method : Compression_Method) return Interfaces.Unsigned_16;
   --  Return the ZIP compression method id for a backup compression method.

   package Source_Entry_Vectors is new Ada.Containers.Indefinite_Vectors
     (Index_Type   => Positive,
      Element_Type => Source_Entry);

   --  What Create_Archive records about a source file besides its content.
   type File_Metadata is record
      Dos_Time       : Interfaces.Unsigned_16 := 0;
      Dos_Date       : Interfaces.Unsigned_16 := 0;
      External_Attrs : Interfaces.Unsigned_32 := 0;
      Has_Owner      : Boolean := False;
      Owner_UID      : Interfaces.Unsigned_32 := 0;
      Owner_GID      : Interfaces.Unsigned_32 := 0;
      Xattr_Blob     : Ada.Strings.Unbounded.Unbounded_String;
      --  Modification time in seconds since 1970 in UTC, or 0 if unknown.
      Modified       : Interfaces.Unsigned_64 := 0;
   end record;

   function Read_File_Metadata
     (Path : Backup.Paths.File_System_Path) return File_Metadata;

   function Analyze_File
     (Path : Backup.Paths.File_System_Path;
      Crc  : out Interfaces.Unsigned_32;
      Size : out Interfaces.Unsigned_64)
      return Write_Result;

   function Crc32_Of_File
     (Path : Backup.Paths.File_System_Path)
      return Interfaces.Unsigned_32;

   function Crc32_Of_Text
     (Text : Ada.Strings.Unbounded.Unbounded_String)
      return Interfaces.Unsigned_32;

   type Content_Identity is record
      Crc32 : Interfaces.Unsigned_32 := 0;
      Size  : Interfaces.Unsigned_64 := 0;
   end record;

   package Content_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Content_Identity);

   --  Expected names entries that must still have the content seen earlier,
   --  because other files rely on it.
   function Create_Archive
     (Output_Path : String;
      Entries     : Source_Entry_Vectors.Vector;
      Expected    : Content_Maps.Map := Content_Maps.Empty_Map)
      return Write_Result;

   function Create_Archive
     (Output_Path : String)
      return Write_Result;
end Backup.Zip;
