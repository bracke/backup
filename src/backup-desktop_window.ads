with Glfw.Windows;
with Guikit.Input.Pending;

--  The one window. GLFW keeps a reference to it, so it lives as long as the
--  program.
package Backup.Desktop_Window is
   type Window_Access is access all Guikit.Input.Pending.Pending_Window;

   Handle : constant Window_Access := new Guikit.Input.Pending.Pending_Window;
   Window : constant Glfw.Windows.Window_Reference := Glfw.Windows.Window_Reference (Handle);
end Backup.Desktop_Window;
