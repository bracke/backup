with Ada.Characters.Conversions;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Strings;
with Backup.Desktop_Commands;
with Backup.Desktop_Settings;
with Hostkit;
with Hostkit.Fs;
with Hostkit.Process;
with Interfaces.C;
with System;

--  A Windows notification area icon for an existing Proton Drive sync. It shows
--  the last result and can pause and resume the sync.
procedure Backup_Tray is
   package C renames Interfaces.C;
   package CLI renames Ada.Command_Line;
   package Commands renames Backup.Desktop_Commands;
   package Fixed renames Ada.Strings.Fixed;
   use Ada.Strings.Unbounded;
   use type Ada.Directories.File_Kind;
   use type C.int;
   use type C.size_t;
   use type C.unsigned;
   use type System.Address;

   subtype Handle is System.Address;
   subtype DWord is C.unsigned;
   type Word_Parameter is mod 2 ** Standard'Address_Size;
   type Long_Parameter is range -2 ** (Standard'Address_Size - 1) .. 2 ** (Standard'Address_Size - 1) - 1;

   type Point is record
      X, Y : C.int := 0;
   end record with Convention => C;

   type Message is record
      Window    : Handle := System.Null_Address;
      Id        : C.unsigned := 0;
      Word      : Word_Parameter := 0;
      Long      : Long_Parameter := 0;
      Time      : DWord := 0;
      Where     : Point;
      Reserved  : DWord := 0;
   end record with Convention => C;

   type GUID is array (1 .. 4) of DWord with Convention => C;

   subtype Tip_Text is C.wchar_array (0 .. 127);
   subtype Info_Text is C.wchar_array (0 .. 255);
   subtype Title_Text is C.wchar_array (0 .. 63);

   --  NOTIFYICONDATAW
   type Icon_Data is record
      Size         : DWord := 0;
      Window       : Handle := System.Null_Address;
      Id           : C.unsigned := 1;
      Flags        : C.unsigned := 0;
      Callback     : C.unsigned := 0;
      Icon         : Handle := System.Null_Address;
      Tip          : Tip_Text := [others => C.wide_nul];
      State        : DWord := 0;
      State_Mask   : DWord := 0;
      Info         : Info_Text := [others => C.wide_nul];
      Version      : C.unsigned := 0;
      Info_Title   : Title_Text := [others => C.wide_nul];
      Info_Flags   : DWord := 0;
      Item         : GUID := [others => 0];
      Balloon_Icon : Handle := System.Null_Address;
   end record with Convention => C;

   type Window_Class is record
      Size        : C.unsigned := 0;
      Style       : C.unsigned := 0;
      Procedure_Address : System.Address := System.Null_Address;
      Class_Extra : C.int := 0;
      Extra       : C.int := 0;
      Instance    : Handle := System.Null_Address;
      Icon        : Handle := System.Null_Address;
      Cursor      : Handle := System.Null_Address;
      Background  : Handle := System.Null_Address;
      Menu_Name   : System.Address := System.Null_Address;
      Class_Name  : System.Address := System.Null_Address;
      Small_Icon  : Handle := System.Null_Address;
   end record with Convention => C;

   WM_DESTROY       : constant := 16#0002#;
   WM_TIMER         : constant := 16#0113#;
   WM_LBUTTONDBLCLK : constant := 16#0203#;
   WM_RBUTTONUP     : constant := 16#0205#;
   WM_TRAY          : constant := 16#8001#;

   NIM_ADD    : constant := 0;
   NIM_MODIFY : constant := 1;
   NIM_DELETE : constant := 2;

   NIF_MESSAGE : constant := 1;
   NIF_ICON    : constant := 2;
   NIF_TIP     : constant := 4;
   NIF_INFO    : constant := 16;

   IDI_APPLICATION : constant := 32_512;
   IDI_WARNING     : constant := 32_515;
   IDI_INFORMATION : constant := 32_516;

   MF_GRAYED : constant := 1;
   --  TPM_RETURNCMD and TPM_NONOTIFY
   Return_Command : constant := 16#0180#;

   Menu_Status : constant := 1;
   Menu_Pause  : constant := 2;
   Menu_Resume : constant := 3;
   Menu_Exit   : constant := 4;

   Poll_Timer    : constant := 1;
   Poll_Ms       : constant := 250;
   Refresh_Polls : constant := 60;  --  15 seconds

   function GetModuleHandleW (Name : System.Address) return Handle
     with Import, Convention => Stdcall, External_Name => "GetModuleHandleW";
   function RegisterClassExW (Class : in out Window_Class) return C.unsigned_short
     with Import, Convention => Stdcall, External_Name => "RegisterClassExW";
   function CreateWindowExW
     (Ex_Style : DWord; Class, Name : C.wchar_array; Style : DWord;
      X, Y, Width, Height : C.int; Parent, Menu, Instance, Parameter : System.Address) return Handle
     with Import, Convention => Stdcall, External_Name => "CreateWindowExW";
   function DefWindowProcW
     (Window : Handle; Id : C.unsigned; Word : Word_Parameter; Long : Long_Parameter) return Long_Parameter
     with Import, Convention => Stdcall, External_Name => "DefWindowProcW";
   function DestroyWindow (Window : Handle) return C.int
     with Import, Convention => Stdcall, External_Name => "DestroyWindow";
   function GetMessageW (Item : in out Message; Window : Handle; First, Last : C.unsigned) return C.int
     with Import, Convention => Stdcall, External_Name => "GetMessageW";
   function DispatchMessageW (Item : Message) return Long_Parameter
     with Import, Convention => Stdcall, External_Name => "DispatchMessageW";
   procedure PostQuitMessage (Status : C.int)
     with Import, Convention => Stdcall, External_Name => "PostQuitMessage";
   function RegisterWindowMessageW (Name : C.wchar_array) return C.unsigned
     with Import, Convention => Stdcall, External_Name => "RegisterWindowMessageW";
   function SetTimer
     (Window : Handle; Id : Word_Parameter; Elapse : C.unsigned; Callback : System.Address) return Word_Parameter
     with Import, Convention => Stdcall, External_Name => "SetTimer";
   --  Name is the number of an icon of the system.
   function LoadIconW (Instance : Handle; Name : Word_Parameter) return Handle
     with Import, Convention => Stdcall, External_Name => "LoadIconW";
   function CreatePopupMenu return Handle
     with Import, Convention => Stdcall, External_Name => "CreatePopupMenu";
   function DestroyMenu (Menu : Handle) return C.int
     with Import, Convention => Stdcall, External_Name => "DestroyMenu";
   function AppendMenuW (Menu : Handle; Flags : C.unsigned; Id : Word_Parameter; Text : C.wchar_array) return C.int
     with Import, Convention => Stdcall, External_Name => "AppendMenuW";
   function TrackPopupMenu
     (Menu : Handle; Flags : C.unsigned; X, Y, Reserved : C.int; Window : Handle; Area : System.Address)
      return C.int
     with Import, Convention => Stdcall, External_Name => "TrackPopupMenu";
   function GetCursorPos (Where : in out Point) return C.int
     with Import, Convention => Stdcall, External_Name => "GetCursorPos";
   function SetForegroundWindow (Window : Handle) return C.int
     with Import, Convention => Stdcall, External_Name => "SetForegroundWindow";
   function MessageBoxW (Window : Handle; Text, Title : C.wchar_array; Kind : C.unsigned) return C.int
     with Import, Convention => Stdcall, External_Name => "MessageBoxW";
   function Shell_NotifyIconW (Action : DWord; Data : in out Icon_Data) return C.int
     with Import, Convention => Stdcall, External_Name => "Shell_NotifyIconW";

   Usage : constant String := "Usage: backup_tray [--program BACKUP] [--quiet] STATE_DIR";
   Name  : constant String := "Proton Drive";

   Program : Unbounded_String := To_Unbounded_String ("backup");
   State   : Unbounded_String;
   Quiet   : Boolean := False;

   Window          : Handle := System.Null_Address;
   Icon            : Icon_Data;
   Taskbar_Created : C.unsigned := 0;
   Status          : Unbounded_String := To_Unbounded_String ("No recorded sync status");
   Initialized     : Boolean := False;
   Changing_Pause  : Boolean := False;
   --  The user asked to see the status that is being read.
   Show_When_Read  : Boolean := False;
   Polls           : Natural := 0;

   function Wide (Text : String) return Wide_String is
   begin
      return Ada.Strings.UTF_Encoding.Wide_Strings.Decode (Text);
   exception
      when Ada.Strings.UTF_Encoding.Encoding_Error =>
         return Ada.Characters.Conversions.To_Wide_String (Text);
   end Wide;

   function To_Windows (Text : String) return C.wchar_array is (C.To_C (Wide (Text)));

   --  Text cut to fit a field that ends with a nul.
   procedure Fill (Target : out C.wchar_array; Text : String) is
      Source : constant Wide_String := Wide (Text);
   begin
      Target := [others => C.wide_nul];
      for Index in 1 .. Natural'Min (Source'Length, Target'Length - 1) loop
         Target (Target'First + C.size_t (Index - 1)) := C.To_C (Source (Source'First + Index - 1));
      end loop;
   end Fill;

   procedure Show (Text : String) is
      Ignored : C.int;
   begin
      Ignored := MessageBoxW (Window, To_Windows (Text), To_Windows (Name), 0);
   end Show;

   function Paused return Boolean is (Backup.Desktop_Settings.Paused (To_String (State)));

   function Has (Word : String) return Boolean is (Index (Status, Word) > 0);

   procedure Start (Flag : String) is
   begin
      Commands.Start
        (Commands.Status_Lane, To_String (Program), [To_Unbounded_String (Flag), State], Timeout_Ms => 15_000);
   end Start;

   --  Bring the icon up to date. With Notice, show the status as a balloon.
   procedure Publish (Action : DWord; Notice : Boolean := False) is
      Time_End : constant Natural := Index (Status, " UTC ");
      Label    : constant String :=
        (if Paused then "Paused"
         elsif Time_End > 0 then Slice (Status, Time_End + 5, Length (Status))
         else To_String (Status));
      Ignored  : C.int;
   begin
      Icon.Size := Icon_Data'Size / 8;
      Icon.Window := Window;
      Icon.Callback := WM_TRAY;
      Icon.Flags := NIF_MESSAGE + NIF_ICON + NIF_TIP + (if Notice then NIF_INFO else 0);
      Icon.Icon := LoadIconW
        (System.Null_Address,
         (if Paused then IDI_INFORMATION
          elsif Has ("Failed") or else Has ("Conflict") or else Has ("Queued") then IDI_WARNING
          else IDI_APPLICATION));
      Fill (Icon.Tip, Name & " - " & Label);
      Fill (Icon.Info, (if Notice then To_String (Status) else ""));
      Fill (Icon.Info_Title, Name);
      Icon.Info_Flags := 1;
      Ignored := Shell_NotifyIconW (Action, Icon);
   end Publish;

   procedure Finish (Item : Commands.Result) is
      Old     : constant Unbounded_String := Status;
      Blanks  : constant Ada.Strings.Maps.Character_Set :=
        Ada.Strings.Maps.To_Set (" " & ASCII.CR & ASCII.LF);
      Nothing_Done : constant String := "Synced uploads 0 downloads 0 renames 0 removals 0 conflicts 0";
   begin
      if Changing_Pause then
         Changing_Pause := False;
         Start ("--sync-status");
         if not Item.Success then
            Show ("Failed to change the sync state in " & To_String (State));
         end if;
         return;
      end if;
      Status := (if Item.Success then Trim (Item.Output, Blanks, Blanks)
                 else To_Unbounded_String ("No recorded sync status"));
      Publish
        (NIM_MODIFY,
         Notice => Initialized and then not Quiet and then Status /= Old
           and then (Has (" UTC Failed") or else Has (" UTC Conflict") or else Has (" UTC Queued")
                     or else Has (" UTC Synced"))
           and then not Has (Nothing_Done));
      Initialized := True;
      if Show_When_Read then
         Show_When_Read := False;
         Show (To_String (Status));
      end if;
   end Finish;

   procedure Poll is
      Item  : Commands.Result;
      Found : Boolean;
   begin
      Commands.Take (Commands.Status_Lane, Item, Found);
      if Found then
         Finish (Item);
      end if;
      Polls := Polls + 1;
      if Polls >= Refresh_Polls then
         Polls := 0;
         if not Commands.Busy (Commands.Status_Lane) then
            Start ("--sync-status");
         end if;
      end if;
   end Poll;

   procedure Show_Status is
   begin
      Show_When_Read := True;
      if not Commands.Busy (Commands.Status_Lane) then
         Start ("--sync-status");
      end if;
   end Show_Status;

   procedure Set_Pause (Flag : String) is
   begin
      if not Commands.Busy (Commands.Status_Lane) then
         Changing_Pause := True;
         Start (Flag);
      end if;
   end Set_Pause;

   procedure Open_Menu is
      Menu    : constant Handle := CreatePopupMenu;
      Where   : Point;
      Choice  : C.int;
      Ignored : C.int;
   begin
      Ignored := AppendMenuW (Menu, 0, Menu_Status, To_Windows ("Show last sync"));
      Ignored := AppendMenuW (Menu, (if Paused then MF_GRAYED else 0), Menu_Pause, To_Windows ("Pause sync"));
      Ignored := AppendMenuW (Menu, (if Paused then 0 else MF_GRAYED), Menu_Resume, To_Windows ("Resume sync"));
      Ignored := AppendMenuW (Menu, 0, Menu_Exit, To_Windows ("Exit tray"));
      Ignored := GetCursorPos (Where);
      --  Without this the menu stays when the user clicks elsewhere.
      Ignored := SetForegroundWindow (Window);
      Choice := TrackPopupMenu (Menu, Return_Command, Where.X, Where.Y, 0, Window, System.Null_Address);
      Ignored := DestroyMenu (Menu);
      case Choice is
         when Menu_Status => Show_Status;
         when Menu_Pause  => Set_Pause ("--sync-pause");
         when Menu_Resume => Set_Pause ("--sync-resume");
         when Menu_Exit   => Ignored := DestroyWindow (Window);
         when others      => null;
      end case;
   end Open_Menu;

   function Handle_Message
     (Target : Handle; Id : C.unsigned; Word : Word_Parameter; Long : Long_Parameter) return Long_Parameter
     with Convention => Stdcall;

   function Handle_Message
     (Target : Handle; Id : C.unsigned; Word : Word_Parameter; Long : Long_Parameter) return Long_Parameter is
   begin
      if Id = WM_TIMER then
         Poll;
      elsif Id = WM_TRAY and then Long = WM_RBUTTONUP then
         Open_Menu;
      elsif Id = WM_TRAY and then Long = WM_LBUTTONDBLCLK then
         Show_Status;
      elsif Id = WM_DESTROY then
         Publish (NIM_DELETE);
         PostQuitMessage (0);
      elsif Taskbar_Created /= 0 and then Id = Taskbar_Created then
         --  Explorer restarted and has forgotten the icon.
         Publish (NIM_ADD);
      else
         return DefWindowProcW (Target, Id, Word, Long);
      end if;
      return 0;
   exception
      when others =>
         return 0;  --  An exception must not pass through Windows.
   end Handle_Message;

   --  Why the program cannot start, or "".
   function Read_Arguments return String is
      Index : Positive := 1;
   begin
      while Index <= CLI.Argument_Count loop
         if CLI.Argument (Index) = "--quiet" then
            Quiet := True;
         elsif CLI.Argument (Index) = "--program" and then Index < CLI.Argument_Count then
            Index := Index + 1;
            Program := To_Unbounded_String (CLI.Argument (Index));
         elsif State = "" and then Fixed.Index (CLI.Argument (Index), "-") /= 1 then
            State := To_Unbounded_String (CLI.Argument (Index));
         else
            return Usage;
         end if;
         Index := Index + 1;
      end loop;
      if State = "" then
         return Usage;
      elsif Hostkit.Fs.Is_Link (To_String (State)) or else not Ada.Directories.Exists (To_String (State))
        or else Ada.Directories.Kind (To_String (State)) /= Ada.Directories.Directory
      then
         return "Missing sync state " & To_String (State);
      elsif Hostkit.Process.Locate (To_String (Program)) = "" then
         return "Missing program " & To_String (Program);
      end if;
      Program := To_Unbounded_String
        (Ada.Directories.Full_Name (Hostkit.Process.Locate (To_String (Program))));
      State := To_Unbounded_String (Ada.Directories.Full_Name (To_String (State)));
      return "";
   end Read_Arguments;

   Class_Name : aliased constant C.wchar_array := C.To_C (Wide_String'("BackupProtonTray"));
   Class      : Window_Class;
   Item       : Message;
   Ignored    : Long_Parameter;
   Problem    : constant String := Read_Arguments;
begin
   if Problem /= "" then
      Show (Problem);
      CLI.Set_Exit_Status (CLI.Failure);
      return;
   end if;
   Class.Size := Window_Class'Size / 8;
   Class.Procedure_Address := Handle_Message'Address;
   Class.Instance := GetModuleHandleW (System.Null_Address);
   Class.Class_Name := Class_Name'Address;
   Taskbar_Created := RegisterWindowMessageW (C.To_C (Wide_String'("TaskbarCreated")));
   if C.unsigned (RegisterClassExW (Class)) /= 0 then
      Window := CreateWindowExW
        (0, Class_Name, To_Windows (Name), 0, 0, 0, 0, 0,
         System.Null_Address, System.Null_Address, Class.Instance, System.Null_Address);
   end if;
   if Window = System.Null_Address or else SetTimer (Window, Poll_Timer, Poll_Ms, System.Null_Address) = 0 then
      Show ("The notification area icon could not be created.");
      CLI.Set_Exit_Status (CLI.Failure);
      return;
   end if;
   Publish (NIM_ADD);
   Start ("--sync-status");
   while GetMessageW (Item, System.Null_Address, 0, 0) > 0 loop
      Ignored := DispatchMessageW (Item);
   end loop;
end Backup_Tray;
