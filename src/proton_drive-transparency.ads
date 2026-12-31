with Jsonlib.Documents;

package Proton_Drive.Transparency is
   Production_Key : constant String := "90a74b3d3ad9cb92e62c4e9c32acc3cc3eff199a32a0ab47a05872c2f15a99c6";
   function Canonical (Email : String) return String;
   --  Draft-10 ECVRF-EDWARDS25519-SHA512-TAI as used by Proton. Empty on failure.
   function Verify_VRF (Identifier, Proof : String; Key : String := Production_Key) return String;
   function Verify_Path
     (Doc : Jsonlib.Documents.Document; Neighbors : Jsonlib.Documents.Node;
      Tree_Hash, VRF_Hash, Data : String; Revision, Min_Epoch : Positive; Absent : Boolean) return Boolean;
end Proton_Drive.Transparency;
