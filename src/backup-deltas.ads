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

   type Delta_Index is record
      Parent_Name   : Ada.Strings.Unbounded.Unbounded_String;
      Parent_Size   : Interfaces.Unsigned_64 := 0;
      Parent_SHA256 : Ada.Strings.Unbounded.Unbounded_String;
      --  Number of archives in the chain, including this one and the full one.
      Depth         : Positive := 1;
      Stored        : Path_Sets.Set;
      Inherited     : Path_Sets.Set;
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

   type Layer is record
      Archive_Path : Ada.Strings.Unbounded.Unbounded_String;
      --  The paths whose current content comes from this archive.
      Owned        : Path_Sets.Set;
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
   --  only those to store in the delta and Index_Text is its index entry.
   --  A file is also stored when its time, mode, owner or extended attributes
   --  changed, because restore takes those from the archive that stores it.
   function Select_Changes
     (Parent_Path : String;
      Output_Path : String;
      Password    : Backup.Encryption.Password_Source;
      Entries     : in out Backup.Scanner.Entry_Vectors.Vector;
      Plan        : out Backup.Incremental.Plan;
      Index_Text  : out Ada.Strings.Unbounded.Unbounded_String;
      Diagnostic  : out Ada.Strings.Unbounded.Unbounded_String)
      return Boolean;
end Backup.Deltas;
