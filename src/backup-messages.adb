with Ada.Characters.Handling;
with Ada.Environment_Variables;
with Ada.Strings.Unbounded;

with Hostkit.Resources;

with Messages.Arguments;
with Messages.Result;
with Messages.Runtime;

package body Backup.Messages is
   use Ada.Strings.Unbounded;

   Runtime : Standard.Messages.Runtime.Instance;
   Locale  : Unbounded_String := To_Unbounded_String ("en");

   --  Looked up beside the program, never in the current directory: backup runs
   --  from anywhere, and a directory it runs in must not supply its messages.
   function Catalog_Path return String is
     (Hostkit.Resources.Beside_Executable ("share/backup/messages.catalog"));

   function Normalize_Locale (Item : String) return String is
      use Ada.Characters.Handling;

      Value     : Unbounded_String;
      Result    : Unbounded_String;
      Separator : Boolean := True;
   begin
      for Ch of Item loop
         exit when Ch = '.' or else Ch = '@';

         if Ch = '_' then
            Append (Value, '-');
         elsif Ch /= ' ' and then Ch /= Character'Val (9) then
            Append (Value, Ch);
         end if;
      end loop;

      if Length (Value) = 0 then
         return "en";
      end if;

      declare
         Raw : constant String := To_String (Value);
      begin
         if Raw = "C" or else Raw = "POSIX" then
            return "en";
         end if;

         for Ch of Raw loop
            if Ch = '-' then
               Append (Result, Ch);
               Separator := True;
            elsif Separator then
               Append (Result, To_Lower (Ch));
               Separator := False;
            else
               Append (Result, To_Lower (Ch));
            end if;
         end loop;
      end;

      if Length (Result) = 0 then
         return "en";
      else
         return To_String (Result);
      end if;
   end Normalize_Locale;

   function Environment_Locale (Name : String) return String is
   begin
      if Ada.Environment_Variables.Exists (Name) then
         declare
            Value : constant String := Ada.Environment_Variables.Value (Name);
         begin
            if Value /= "" then
               return Value;
            end if;
         end;
      end if;

      return "";
   end Environment_Locale;

   procedure Set_Locale (Locale_Name : String) is
   begin
      Locale := To_Unbounded_String (Normalize_Locale (Locale_Name));
   end Set_Locale;

   procedure Detect_System_Locale is
      Value : Unbounded_String;
   begin
      Value := To_Unbounded_String (Environment_Locale ("LC_ALL"));

      if Length (Value) = 0 then
         Value := To_Unbounded_String (Environment_Locale ("LC_MESSAGES"));
      end if;

      if Length (Value) = 0 then
         Value := To_Unbounded_String (Environment_Locale ("LANG"));
      end if;

      Set_Locale (To_String (Value));
   end Detect_System_Locale;

   function Current_Locale return String is
   begin
      return To_String (Locale);
   end Current_Locale;

   function Render_Once
     (Locale_Name : String;
      Key         : String;
      Args        : Standard.Messages.Arguments.Arguments;
      Text        : out Unbounded_String) return Boolean
   is
      use type Standard.Messages.Result.Render_Status;

      Result : constant Standard.Messages.Result.Render_Result :=
        Standard.Messages.Runtime.Render
          (Item      => Runtime,
           Locale    => Locale_Name,
           Key       => Key,
           Arguments => Args);
   begin
      if Result.Status = Standard.Messages.Result.Success then
         Text := To_Unbounded_String (Standard.Messages.Result.Output_Text (Result.Text));
         return True;
      else
         Text := Null_Unbounded_String;
         return False;
      end if;
   end Render_Once;

   function Parent_Locale (Locale_Name : String) return String is
   begin
      for Index_Value in reverse Locale_Name'Range loop
         if Locale_Name (Index_Value) = '-' then
            if Index_Value = Locale_Name'First then
               return "";
            else
               return Locale_Name (Locale_Name'First .. Index_Value - 1);
            end if;
         end if;
      end loop;

      return "";
   end Parent_Locale;

   --  The catalog key for a text: lower-case words joined by underscores. The
   --  generator of the catalog makes the same keys.
   function Text_Key (Text : String) return String is
      Result : Unbounded_String := To_Unbounded_String ("text.");
      Gap    : Boolean := False;
      First  : Boolean := True;
   begin
      for Ch of Text loop
         if Ada.Characters.Handling.Is_Alphanumeric (Ch) and then Character'Pos (Ch) < 128 then
            if Gap and then not First then
               Append (Result, '_');
            end if;
            Append (Result, Ada.Characters.Handling.To_Lower (Ch));
            Gap := False;
            First := False;
         else
            Gap := True;
         end if;
      end loop;
      return To_String (Result);
   end Text_Key;

   function Translate (Text : String; Labels : Boolean := False) return String is

      --  Blanks at the start and a colon at the end are kept.
      function Part (Text : String) return String is
         First  : Positive := Text'First;
         Last   : Natural := Text'Last;
         Name   : Unbounded_String := Locale;
         Output : Unbounded_String;
         Args   : Standard.Messages.Arguments.Arguments;
      begin
         while First <= Last and then Text (First) = ' ' loop
            First := First + 1;
         end loop;
         if First <= Last and then Text (Last) = ':' then
            Last := Last - 1;
         end if;
         --  A single word in an error is more likely a file name.
         if First > Last
           or else (not Labels and then (for all Ch of Text (First .. Last) => Ch /= ' '))
         then
            return Text;
         end if;
         while Length (Name) > 0 loop
            if Render_Once (To_String (Name), Text_Key (Text (First .. Last)), Args, Output) then
               return Text (Text'First .. First - 1) & To_String (Output) & Text (Last + 1 .. Text'Last);
            end if;
            Name := To_Unbounded_String (Parent_Locale (To_String (Name)));
         end loop;
         return Text;
      end Part;

      Result : Unbounded_String;
      First  : Positive := Text'First;
   begin
      if Locale = "en" then
         return Text;
      end if;
      for I in Text'First .. Text'Last - 1 loop
         if Text (I .. I + 1) = ": " and then I >= First then
            Append (Result, Part (Text (First .. I - 1)) & ": ");
            First := I + 2;
         end if;
      end loop;
      return To_String (Result) & Part (Text (First .. Text'Last));
   end Translate;

   function Render (Key : String; Args : Standard.Messages.Arguments.Arguments)
      return String
   is
      Locale_Name : Unbounded_String := Locale;
      Output      : Unbounded_String;
   begin
      while Length (Locale_Name) > 0 loop
         if Render_Once (To_String (Locale_Name), Key, Args, Output) then
            return To_String (Output);
         end if;

         Locale_Name :=
           To_Unbounded_String (Parent_Locale (To_String (Locale_Name)));
      end loop;

      if Render_Once ("en", Key, Args, Output) then
         return To_String (Output);
      end if;

      return Key;
   end Render;

   function Text (Key : String) return String is
      Args : Standard.Messages.Arguments.Arguments;
   begin
      return Render (Key, Args);
   end Text;

   function Text
     (Key       : String;
      Arg_Key   : String;
      Arg_Value : String) return String
   is
      Args : Standard.Messages.Arguments.Arguments;
   begin
      Standard.Messages.Arguments.Set (Args, Arg_Key, Arg_Value);
      declare
         Result : constant String := Render (Key, Args);
      begin
         --  Without a catalog, still show the value: it may be the only reason
         --  given for a failure.
         return (if Result = Key then Key & ": " & Arg_Value else Result);
      end;
   end Text;

begin
   Standard.Messages.Runtime.Initialize (Runtime, Catalog_Path);
   Detect_System_Locale;
end Backup.Messages;
