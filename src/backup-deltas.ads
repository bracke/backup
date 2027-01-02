with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;
with Interfaces;

with Backup.Encryption;
with Backup.Incremental;
with Backup.Manifest;
with Backup.Scanner;
with Backup.Verify;
with Backup.Zip;

--  Delta archives hold only the entries that changed since a parent archive.
--
--  The first ZIP entry of a delta is an index. It names the parent, records the
--  parent's size and SHA-256, and lists every path of the backup as either
--  stored here or inherited from the parent. A path in neither list was removed.
--  A chain runs from a delta through its parents to one full archive, all in the
--  same directory.
package Backup.Deltas is
   Index_Path : constant String := Backup.Manifest.Delta_Index_Path;

   package Path_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

   --  A file whose content is stored once, under another path.
   type Copied_File is record
      Source      : Ada.Strings.Unbounded.Unbounded_String;
      --  Source is a path of the parent's backup, not of this archive.
      From_Parent : Boolean := False;
      Crc32       : Interfaces.Unsigned_32 := 0;
      Size        : Interfaces.Unsigned_64 := 0;
      Metadata    : Backup.Zip.File_Metadata;
      Hard_Link   : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   package Copy_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Copied_File);

   package Text_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => String);

   type Delta_Index is record
      --  False for an archive without an index.
      Present       : Boolean := False;
      --  Empty for a full archive.
      Parent_Name   : Ada.Strings.Unbounded.Unbounded_String;
      Parent_Size   : Interfaces.Unsigned_64 := 0;
      Parent_SHA256 : Ada.Strings.Unbounded.Unbounded_String;
      --  Number of archives in the chain, including this one and the full one.
      Depth         : Positive := 1;
      Stored        : Path_Sets.Set;
      Inherited     : Path_Sets.Set;
      Copies        : Copy_Maps.Map;
      --  SHA-256 of the content of stored files, to find later copies.
      Digests       : Text_Maps.Map;
   end record;

   type Read_Status is
     (Read_Full,
      Read_Delta,
      Read_Failed);

   --  Read only the index, without verifying the rest of the archive.
   --  An encrypted archive is decrypted only if its envelope marks it as a delta.
   function Read_Index
     (Archive_Path : String;
      Password     : Backup.Encryption.Password_Source;
      Index        : out Delta_Index;
      Diagnostic   : out Ada.Strings.Unbounded.Unbounded_String)
      return Read_Status;

   package Target_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Backup.Verify.Entry_Vectors.Vector,
      "="          => Backup.Verify.Entry_Vectors."=");

   type Layer is record
      Archive_Path : Ada.Strings.Unbounded.Unbounded_String;
      --  What to restore from each entry of this archive: the entry itself
      --  unless a later archive replaced it, and every copy of its content.
      Targets      : Target_Maps.Map;
   end record;

   package Layer_Vectors is new Ada.Containers.Indefinite_Vectors
     (Index_Type   => Positive,
      Element_Type => Layer);

   package Entry_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (Key_Type     => String,
      Element_Type => Backup.Verify.Verified_Entry,
      "="          => Backup.Verify."=");

   type Chain is record
      --  The requested archive first, the full archive last.
      Layers : Layer_Vectors.Vector;
      --  The complete backup that the requested archive stands for.
      View   : Entry_Maps.Map;
      --  Known SHA-256 sums of the files in View.
      Digests : Text_Maps.Map;
   end record;

   --  Verify an archive and every parent it depends on.
   --  A full archive is a chain of one.
   function Load_Chain
     (Archive_Path : String;
      Password     : Backup.Encryption.Password_Source;
      Result       : out Chain;
      Diagnostic   : out Ada.Strings.Unbounded.Unbounded_String)
      return Boolean;

   --  Compare the scanned entries with Parent_Path. On success, Entries keeps
   --  only those to store in the delta and Index describes the rest.
   --  A file is also stored when its time, mode, owner or extended attributes
   --  changed, because restore takes those from the archive that stores it.
   function Select_Changes
     (Parent_Path : String;
      Output_Path : String;
      Password    : Backup.Encryption.Password_Source;
      Deduplicate : Boolean;
      Entries     : in out Backup.Scanner.Entry_Vectors.Vector;
      Plan        : out Backup.Incremental.Plan;
      Index       : out Delta_Index;
      Diagnostic  : out Ada.Strings.Unbounded.Unbounded_String)
      return Boolean;

   --  Take every file with the same content as an earlier one out of Entries
   --  and record it in Index, for a full archive.
   function Select_Distinct
     (Entries    : in out Backup.Scanner.Entry_Vectors.Vector;
      Index      : out Delta_Index;
      Diagnostic : out Ada.Strings.Unbounded.Unbounded_String)
      return Boolean;

   function Image
     (Index : Delta_Index) return Ada.Strings.Unbounded.Unbounded_String;
   --  The content of the index entry.

   --  The content that the copies in Index rely on, by stored path.
   function Expected_Content (Index : Delta_Index) return Backup.Zip.Content_Maps.Map;

   --  Add the copies recorded in the index of an unencrypted archive to Entries,
   --  which verification fills only with what is stored.
   procedure Append_Copies
     (Zip_Path : String;
      Entries  : in out Backup.Verify.Entry_Vectors.Vector);
end Backup.Deltas;
