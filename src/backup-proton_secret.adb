with Ada.Text_IO;
with CryptoLib.Secure_Wipe;
with Hostkit.Descriptors;
with Hostkit.Terminal_Control;

function Backup.Proton_Secret (Label : String) return String is
   package Terminal renames Hostkit.Terminal_Control;
   Input : constant Hostkit.Descriptors.Descriptor := Hostkit.Descriptors.Standard_Input;
   Saved : Terminal.Mode;
   Hidden : Boolean := False;
   Value : String (1 .. 4097);
   Last : Natural;
begin
   if not Terminal.Save_Mode (Input, Saved) or else not Terminal.Set_Echo (Input, False) then
      raise Ada.Text_IO.Use_Error;
   end if;
   Hidden := True;
   Ada.Text_IO.Put (Ada.Text_IO.Standard_Error, Label & ": ");
   Ada.Text_IO.Flush (Ada.Text_IO.Standard_Error);
   Ada.Text_IO.Get_Line (Value, Last);
   if not Terminal.Restore_Mode (Input, Saved) then
      raise Ada.Text_IO.Use_Error;
   end if;
   Hidden := False;
   Ada.Text_IO.New_Line (Ada.Text_IO.Standard_Error);
   if Last = Value'Last or else Last = 0 then
      raise Ada.Text_IO.Data_Error;
   end if;
   return Result : constant String := Value (1 .. Last) do
      CryptoLib.Secure_Wipe.Wipe (Value'Address, Value'Length);
   end return;
exception
   when others =>
      CryptoLib.Secure_Wipe.Wipe (Value'Address, Value'Length);
      if Hidden and then not Terminal.Restore_Mode (Input, Saved) then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "Unable to restore terminal echo");
      end if;
      raise;
end Backup.Proton_Secret;
