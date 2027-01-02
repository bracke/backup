with Ada.Calendar;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with A11y.Hosts;
with Backup.Desktop_View;
with Backup.Desktop_Window;
with Glfw.Input.Keys.Codes;
with Glfw.Input.Mouse;
with Glfw.Windows.Clipboard;
with Glfw.Windows.Content_Scale;
with Glfw.Windows.Native;
with Guikit.Accessibility.Session;
with Guikit.Display_Scale;
with Guikit.Draw;
with Guikit.Fonts;
with Guikit.Input.Pending;
with Guikit.Layout;
with Guikit.Row_Form;
with Guikit.Text;
with Guikit.Text_Fields;
with Guikit.Utf8.Editing;
with Guikit.Vulkan;
with Hostkit.Console;
with Hostkit.Fs;
with Hostkit.Process;

--  A window for an existing Proton Drive sync: its last result, pause and
--  resume, single runs, and the setup of the background service.
procedure Backup_Desktop is
   package CLI renames Ada.Command_Line;
   package Form renames Guikit.Row_Form;
   package Pending renames Guikit.Input.Pending;
   package Vk renames Guikit.Vulkan;
   package Win renames Glfw.Windows;
   use Ada.Strings.Unbounded;
   use Backup.Desktop_Window;
   use type Ada.Calendar.Time;
   use type Ada.Directories.File_Kind;
   use type Form.Change_Kind;
   use type Glfw.Input.Mouse.Button;
   use type Glfw.Size;
   use type Guikit.Draw.Text_Render_Status;
   use type Guikit.Input.Key_Code;

   Usage : constant String :=
     "Usage: backup_desktop [--program BACKUP] [--smoke] STATE_DIR" & ASCII.LF
     & "Shows and controls the Proton Drive sync that keeps its state in STATE_DIR.";

   Base_Line_Height : constant := 20;
   Base_Width       : constant := 860;
   Base_Height      : constant := 780;
   Refresh_Seconds  : constant := 10.0;
   Window_Id        : constant Guikit.Accessibility.Window_Id := 1;

   Renderer    : Vk.Vulkan_Renderer;
   Text        : Guikit.Text.Renderer;
   Controls    : Form.Form;
   Scale       : Float := 1.0;
   Line_Height : Positive := Base_Line_Height;
   Frame_W     : Glfw.Size := 0;
   Frame_H     : Glfw.Size := 0;

   Program : Unbounded_String := To_Unbounded_String ("backup");
   State   : Unbounded_String;
   Smoke   : Boolean := False;

   function Frame_Width return Natural is (Natural (Frame_W));
   function Frame_Height return Natural is (Natural (Frame_H));

   procedure Fail (Message : String) is
   begin
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "backup_desktop: " & Message);
      CLI.Set_Exit_Status (CLI.Failure);
   end Fail;

   --  False if the program should end.
   function Read_Arguments return Boolean is
      Index : Positive := 1;
   begin
      while Index <= CLI.Argument_Count loop
         if CLI.Argument (Index) = "--help" then
            Ada.Text_IO.Put_Line (Usage);
            return False;
         elsif CLI.Argument (Index) = "--smoke" then
            Smoke := True;
         elsif CLI.Argument (Index) = "--program" and then Index < CLI.Argument_Count then
            Index := Index + 1;
            Program := To_Unbounded_String (CLI.Argument (Index));
         elsif State = "" and then CLI.Argument (Index) /= "" and then CLI.Argument (Index) (1) /= '-' then
            State := To_Unbounded_String (CLI.Argument (Index));
         else
            Fail (Usage);
            return False;
         end if;
         Index := Index + 1;
      end loop;
      if State = "" then
         Fail (Usage);
         return False;
      elsif Hostkit.Fs.Is_Link (To_String (State))
        or else not Ada.Directories.Exists (To_String (State))
        or else Ada.Directories.Kind (To_String (State)) /= Ada.Directories.Directory
      then
         Fail ("STATE_DIR must be an existing folder that is no link");
         return False;
      end if;
      declare
         Found : constant String := Hostkit.Process.Locate (To_String (Program));
      begin
         if Found = "" then
            Fail ("cannot find the program " & To_String (Program));
            return False;
         end if;
         Program := To_Unbounded_String (Ada.Directories.Full_Name (Found));
      end;
      State := To_Unbounded_String (Ada.Directories.Full_Name (To_String (State)));
      return True;
   end Read_Arguments;

   function Load_Fonts return Boolean is
      Folders : Guikit.Text.Font_Path_Vectors.Vector;
   begin
      for Folder of Hostkit.Fs.Font_Directories loop
         Folders.Append (To_String (Folder));
      end loop;
      declare
         Primary : constant String := Guikit.Fonts.Default_Font_Path (Font_Directories => Folders);
      begin
         return Primary /= ""
           and then Guikit.Text.Initialize
             (Text, Primary,
              Guikit.Fonts.Fallback_Font_Paths
                (Primary => Primary, Font_Directories => Folders, Colour_Bitmaps => False),
              Pixel_Size  => Line_Height * 4 / 5,
              Cell_Width  => Guikit.Layout.Caret_Advance_Width (Line_Height),
              Cell_Height => Line_Height) = Guikit.Draw.Text_Render_Success;
      end;
   end Load_Fonts;

   --  Read the size of the window. True if the frame must be drawn again.
   function Follow_Size return Boolean is
      Old_W            : constant Glfw.Size := Frame_W;
      Old_H            : constant Glfw.Size := Frame_H;
      Window_W, Window_H : Glfw.Size;
      X_Scale, Y_Scale : Float;
      New_Scale        : Float;
   begin
      Win.Get_Size (Window, Window_W, Window_H);
      Win.Get_Framebuffer_Size (Window, Frame_W, Frame_H);
      Win.Content_Scale.Get (Window, X_Scale, Y_Scale);
      New_Scale := Guikit.Display_Scale.Display_Scale
        (Frame_Width, Natural (Window_W), Float'Max (X_Scale, Y_Scale), Scale);
      if New_Scale /= Scale then
         Scale := New_Scale;
         Line_Height := Guikit.Display_Scale.Scaled (Base_Line_Height, Scale);
         return Load_Fonts or else True;
      end if;
      return Old_W /= Frame_W or else Old_H /= Frame_H;
   end Follow_Size;

   --  A position in the window as one in the frame.
   function To_Frame (Position : Integer) return Integer is
      Window_W, Window_H : Glfw.Size;
   begin
      Win.Get_Size (Window, Window_W, Window_H);
      return (if Position < 0 then -1
              else Integer (Float (Position)
                            * Guikit.Display_Scale.Pixel_Ratio (Frame_Width, Natural (Window_W), 1.0)));
   end To_Frame;

   function To_Frame (Position : Glfw.Input.Mouse.Coordinate) return Integer is
     (To_Frame (Integer (Glfw.Input.Mouse.Coordinate'Truncation (Position))));

   --  Show the controls as they are now.
   procedure Renew is
      Advance : constant Positive := Positive'Max (1, Guikit.Layout.Caret_Advance_Width (Line_Height));
   begin
      Form.Set_Rows (Controls, Backup.Desktop_View.Rows (Positive'Max (20, Frame_Width / Advance - 6)));
      Handle.Mark_Dirty;
   end Renew;

   procedure Draw is
      Rectangles : Guikit.Draw.Rectangle_Command_Vectors.Vector;
      Texts      : Guikit.Draw.Text_Command_Vectors.Vector;
      Nodes      : Guikit.Draw.Accessibility_Node_Vectors.Vector;
      Ignored    : Vk.Vulkan_Status;
   begin
      Vk.Ensure_Ready (Renderer, Window, Frame_Width, Frame_Height);
      if not Vk.Swapchain_Ready (Renderer) then
         return;
      end if;
      Form.Build_Frame
        (Controls,
         Title         => To_Unbounded_String (Backup.Desktop_View.Title),
         Close_Label   => To_Unbounded_String ("Close"),
         X             => 0,
         Y             => 0,
         Width         => Frame_Width,
         Height        => Frame_Height,
         Clip_Width    => Frame_Width,
         Clip_Height   => Frame_Height,
         Line_Height   => Line_Height,
         Focused       => True,
         Hover_X       => To_Frame (Handle.Mouse_X),
         Hover_Y       => To_Frame (Handle.Mouse_Y),
         Rectangles    => Rectangles,
         Text          => Texts,
         Accessibility => Nodes);
      Guikit.Accessibility.Session.Publish (Window_Id, Nodes);
      Ignored := Vk.Present_Frame
        (Renderer,
         Vk.Build_Submission
           (Rectangles, Guikit.Draw.Triangle_Command_Vectors.Empty_Vector,
            Guikit.Draw.Icon_Command_Vectors.Empty_Vector, Guikit.Draw.Rectangle_Command_Vectors.Empty_Vector,
            (Width => Frame_Width, Height => Frame_Height, Line_Height => Line_Height, others => 0),
            Guikit.Draw.Theme_Dark,
            Guikit.Text.Build_Glyphs (Text, Texts, Guikit.Draw.Text_Command_Vectors.Empty_Vector)),
         Frame_Width, Frame_Height);
   end Draw;

   procedure Take_Changes is
   begin
      loop
         declare
            Change : constant Form.Change := Form.Take_Change (Controls);
         begin
            exit when Change.Kind = Form.Nothing;
            Backup.Desktop_View.Apply (Change);
         end;
      end loop;
      Renew;
   end Take_Changes;

   --  Leave a question or file list, or else the program.
   procedure Leave is
   begin
      if Backup.Desktop_View.Go_Back then
         Renew;
      else
         Win.Set_Should_Close (Window, True);
      end if;
   end Leave;

   procedure Press (X, Y : Integer) is
      Close : constant Guikit.Layout.Close_Button_Layout :=
        Guikit.Layout.Panel_Close_Button (0, 0, Frame_Width, Frame_Height, Line_Height);
      Taken : Boolean := False;
   begin
      if Close.Visible and then not Form.List_Is_Open (Controls)
        and then X in Close.X .. Close.X + Close.Width and then Y in Close.Y .. Close.Y + Close.Height
      then
         Leave;
         return;
      end if;
      Form.Press_Scrollbar (Controls, X, Y, Taken);
      if not Taken and then Form.Click (Controls, X, Y) then
         --  A press in a text field puts the caret there.
         if Form.In_Text (Controls)
           and then Guikit.Text_Fields.Contains (Form.Drawn_Text (Controls), X, Y)
         then
            declare
               Field : Guikit.Text_Fields.Field_State := Form.Focused_Text (Controls);
            begin
               Guikit.Text_Fields.Place_Caret
                 (Field, Guikit.Text_Fields.Cursor_At (Form.Drawn_Text (Controls), To_String (Field.Text), X));
               Form.Select_Text (Controls, Field);
            end;
         end if;
         Take_Changes;
      end if;
      Handle.Mark_Dirty;
   end Press;

   procedure Replace_Field (Field : Guikit.Text_Fields.Field_State) is
   begin
      Form.Set_Text (Controls, To_String (Field.Text));
      Form.Select_Text (Controls, Field);
      Take_Changes;
   end Replace_Field;

   --  Keys of the text field with the keyboard. False if it has no use for it.
   function Edit (Key : Guikit.Input.Key_Code; Modifiers : Guikit.Input.Modifier_Set) return Boolean is
      Field   : Guikit.Text_Fields.Field_State := Form.Focused_Text (Controls);
      Content : constant String := To_String (Field.Text);
      Control : constant Boolean := Modifiers (Guikit.Input.Control_Key) or else Modifiers (Guikit.Input.Meta_Key);

      procedure Move (Position : Natural) is
      begin
         Guikit.Text_Fields.Place_Caret (Field, Position, Extend => Modifiers (Guikit.Input.Shift_Key));
         Form.Select_Text (Controls, Field);
      end Move;
   begin
      case Key is
         when Guikit.Input.Key_Left =>
            Move (if Control then Guikit.Utf8.Editing.Previous_Word_Boundary (Content, Field.Cursor)
                  else Guikit.Utf8.Editing.Previous_Boundary (Content, Field.Cursor));
         when Guikit.Input.Key_Right =>
            Move (if Control then Guikit.Utf8.Editing.Next_Word_Boundary (Content, Field.Cursor)
                  else Guikit.Utf8.Editing.Next_Boundary (Content, Field.Cursor));
         when Guikit.Input.Key_Home =>
            Move (0);
         when Guikit.Input.Key_End =>
            Move (Content'Length);
         when Guikit.Input.Key_Backspace | Guikit.Input.Key_Delete =>
            Guikit.Text_Fields.Delete (Field, Backward => Key = Guikit.Input.Key_Backspace, By_Word => Control);
            Replace_Field (Field);
         when Guikit.Input.Key_A | Guikit.Input.Key_C | Guikit.Input.Key_V | Guikit.Input.Key_X =>
            if not Control then
               return False;
            elsif Key = Guikit.Input.Key_A then
               Guikit.Text_Fields.Choose_All (Field);
               Form.Select_Text (Controls, Field);
            elsif Key = Guikit.Input.Key_V then
               Guikit.Text_Fields.Insert (Field, Win.Clipboard.Get (Window));
               Replace_Field (Field);
            elsif Guikit.Text_Fields.Selected_Text (Field) /= "" then
               Win.Clipboard.Set (Window, Guikit.Text_Fields.Selected_Text (Field));
               if Key = Guikit.Input.Key_X then
                  Guikit.Text_Fields.Delete (Field, Backward => True);
                  Replace_Field (Field);
               end if;
            end if;
         when others =>
            return False;
      end case;
      return True;
   end Edit;

   procedure Press_Key (Key : Guikit.Input.Key_Code; Modifiers : Guikit.Input.Modifier_Set) is
   begin
      if Key = Guikit.Input.Key_Escape and then not Form.List_Is_Open (Controls) then
         Leave;
      elsif Form.In_Text (Controls) and then not Form.List_Is_Open (Controls) and then Edit (Key, Modifiers) then
         null;
      elsif Form.Handle_Key (Controls, Key, Modifiers) then
         Take_Changes;
      end if;
      Handle.Mark_Dirty;
   end Press_Key;

   procedure Type_Character (Code : Natural) is
      Field : Guikit.Text_Fields.Field_State;
   begin
      if Form.List_Is_Open (Controls) then
         Form.Type_In_List (Controls, Guikit.Utf8.Encode (Code));
      elsif Form.In_Text (Controls) then
         Field := Form.Focused_Text (Controls);
         Guikit.Text_Fields.Insert (Field, Guikit.Utf8.Encode (Code));
         Replace_Field (Field);
      end if;
      Handle.Mark_Dirty;
   end Type_Character;

   Dragging : Boolean := False;

   procedure Handle_Input is
      Item  : Pending.Event;
      Taken : Boolean;
   begin
      loop
         Handle.Take (Item, Taken);
         exit when not Taken;
         case Item.Kind is
            when Pending.Character_Input =>
               Type_Character (Item.Code);
            when Pending.Key_Input =>
               Press_Key (Glfw.Input.Keys.Codes.To_Key_Code (Item.Key),
                          Glfw.Input.Keys.Codes.To_Modifiers (Item.Modifiers));
            when Pending.Button_Input =>
               if Item.Button = Glfw.Input.Mouse.Left_Button then
                  Dragging := Item.Pressed;
                  if Item.Pressed then
                     Press (To_Frame (Item.X), To_Frame (Item.Y));
                  end if;
               end if;
            when Pending.Scroll_Input =>
               Form.Scroll (Controls, -3 * Item.Notches);
               Handle.Mark_Dirty;
         end case;
      end loop;
      if Dragging and then Handle.Dirty then
         Form.Drag_Scrollbar (Controls, To_Frame (Handle.Mouse_Y));
      end if;
   end Handle_Input;

   --  A screen reader acts on a control as a press in its middle does.
   procedure Serve_Screen_Reader is
      From : Guikit.Accessibility.Window_Id;
      Item : A11y.Hosts.Request;
   begin
      Guikit.Accessibility.Session.Service;
      Guikit.Accessibility.Session.Set_Active
        (if Win.Focused (Window) then Window_Id else Guikit.Accessibility.No_Window);
      while Guikit.Accessibility.Session.Next_Request (From, Item) loop
         Press (Guikit.Accessibility.Centre_X (Item), Guikit.Accessibility.Centre_Y (Item));
      end loop;
   end Serve_Screen_Reader;

   procedure Run is
      Last_Refresh : Ada.Calendar.Time := Ada.Calendar.Clock;
   begin
      loop
         Vk.Wait_For_Events (0.05);
         Vk.Poll_Events;
         Serve_Screen_Reader;
         Handle_Input;
         if Win.Should_Close (Window) then
            exit when not Backup.Desktop_View.Working;
            Win.Set_Should_Close (Window, False);
            Backup.Desktop_View.Explain_Waiting;
            Renew;
         end if;
         if Ada.Calendar.Clock - Last_Refresh >= Refresh_Seconds then
            Last_Refresh := Ada.Calendar.Clock;
            Backup.Desktop_View.Refresh;
         end if;
         if Backup.Desktop_View.Update or else Follow_Size then
            Renew;
         end if;
         if Handle.Dirty and then Frame_Width > 0 and then Frame_Height > 0 then
            Handle.Clear_Dirty;
            Draw;
         end if;
      end loop;
   end Run;

   --  Draw without a user and say whether something can be seen.
   procedure Check_Drawing is
      Seen : Boolean;
   begin
      Vk.Set_Readback_Enabled (Renderer, True);
      for Frame in 1 .. 20 loop
         Vk.Poll_Events;
         if Backup.Desktop_View.Update or else Follow_Size then
            Renew;
         end if;
         Draw;
         delay 0.05;
      end loop;
      Vk.Settle_Readback (Renderer);
      Seen := Vk.Readback_Region_Has_Ink (Renderer, 0, 0, Frame_Width, Frame_Height / 2, 0.003)
        and then Vk.Readback_Region_Has_Ink
          (Renderer, 0, Frame_Height - 3 * Line_Height, Frame_Width, 3 * Line_Height, 0.003);
      Ada.Text_IO.Put_Line ("backup_desktop smoke: " & (if Seen then "PASS" else "FAIL"));
      if not Seen then
         CLI.Set_Exit_Status (CLI.Failure);
      end if;
   end Check_Drawing;

begin
   Hostkit.Console.Attach_To_Parent_Console;
   if not Read_Arguments then
      return;
   end if;
   if not Load_Fonts then
      Fail ("found no font to draw text with");
      return;
   end if;
   Glfw.Init;
   Vk.Configure_Window_Hints;
   Win.Init (Window, Base_Width, Base_Height, "Proton Drive sync");
   Win.Content_Scale.Watch (Window);
   for Callback in Win.Callbacks.Kind loop
      if Callback in Win.Callbacks.Char | Win.Callbacks.Key | Win.Callbacks.Mouse_Button
        | Win.Callbacks.Mouse_Position | Win.Callbacks.Mouse_Scroll | Win.Callbacks.Mouse_Enter
      then
         Win.Enable_Callback (Window, Callback);
      end if;
   end loop;
   Win.Show (Window);
   Backup.Desktop_View.Open (To_String (Program), To_String (State));
   if Follow_Size then
      Renew;
   end if;
   Guikit.Accessibility.Session.Start;
   Guikit.Accessibility.Session.Attach_Window (Window_Id, Win.Native.Handle (Window));
   if Smoke then
      Check_Drawing;
   else
      Run;
   end if;
   Guikit.Accessibility.Session.Forget (Window_Id);
   Guikit.Accessibility.Session.Stop;
   Vk.Shutdown (Renderer);
   Glfw.Shutdown;
end Backup_Desktop;
