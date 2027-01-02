package Backup.Messages is
   procedure Set_Locale (Locale_Name : String);
   procedure Detect_System_Locale;
   function Current_Locale return String;
   function Text (Key : String) return String;
   function Text
     (Key       : String;
      Arg_Key   : String;
      Arg_Value : String) return String;

   --  Text in the language of the user, as far as the catalog has it. The parts
   --  between ": " are looked up by their English text, so that paths and option
   --  syntax stay as they are. Labels allows parts of a single word.
   function Translate (Text : String; Labels : Boolean := False) return String;
end Backup.Messages;
