with Ada.Command_Line;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Backup.Proton_Secret;
with CryptoLib.Secure_Wipe;
with Hostkit.Descriptors;
with Proton_Drive.Accounts;

procedure Backup_Proton_Live_Tests is
   package CLI renames Ada.Command_Line;
   package Native renames Proton_Drive.Accounts;
   use Ada.Strings.Unbounded;
   use Ada.Text_IO;
   use type Proton_Drive.SDK_Status, Native.Transfer_Outcome, Native.Archive_State;

   Required : Native.Login_Methods;
   Used : aliased Native.Login_Methods;
   User : Native.Account;
   Active : Boolean := False;
   Diagnostic : Unbounded_String;
   Compare : Boolean := False;
   Remote, Local : Unbounded_String;
   Source : Native.Archive_State := Native.No_Archive;
   Invalid_Arguments, Check_Failed : exception;

   procedure Usage is
   begin
      Put_Line ("backup_proton_live_tests --live [--require-security-key] [--require-captcha]"
                & " [--compare MY_FILES_PATH LOCAL_FILE]");
      Put_Line ("Use a disposable Proton account. Sign-in can trigger a real verification message.");
      Put_Line ("Credentials are prompted in a terminal. No session is saved. The test signs out on completion.");
   end Usage;

   procedure Parse is
      I : Positive := 2;
   begin
      if CLI.Argument_Count = 0 or else CLI.Argument (1) /= "--live" then
         raise Invalid_Arguments;
      end if;
      while I <= CLI.Argument_Count loop
         if CLI.Argument (I) = "--require-security-key" and then not Required.Security_Key then
            Required.Security_Key := True;
         elsif CLI.Argument (I) = "--require-captcha" and then not Required.Captcha then
            Required.Captcha := True;
         elsif CLI.Argument (I) = "--compare" and then I + 2 = CLI.Argument_Count then
            Remote := To_Unbounded_String (CLI.Argument (I + 1));
            Local := To_Unbounded_String (CLI.Argument (I + 2));
            if not Native.Valid_Creation_Path (To_String (Remote)) then
               raise Invalid_Arguments;
            end if;
            Source := Native.Inspect_Archive (To_String (Local));
            if Source = Native.No_Archive then
               raise Invalid_Arguments;
            end if;
            Compare := True;
            exit;
         else
            raise Invalid_Arguments;
         end if;
         I := I + 1;
      end loop;
   end Parse;

   procedure Require (OK : Boolean; Failure : String) is
   begin
      if not OK then
         Put_Line (Standard_Error, Failure);
         raise Check_Failed;
      end if;
   end Require;

   procedure Sign_Out is
   begin
      if Active then
         Active := False;
         if not Native.Logout (User) then
            Put_Line (Standard_Error, "Sign-out unconfirmed. Revoke this session in your Proton account.");
            CLI.Set_Exit_Status (CLI.Failure);
         else
            Put_Line ("Proton sign-out confirmed.");
         end if;
      end if;
   exception
      when others =>
         Put_Line (Standard_Error, "Sign-out failed. Revoke this session in your Proton account.");
         CLI.Set_Exit_Status (CLI.Failure);
   end Sign_Out;

   procedure Check_Content is
      Password : String := Backup.Proton_Secret ("Proton mailbox password");
      Report : aliased Native.Transfer_Report;
      Status : Proton_Drive.SDK_Status;
   begin
      Status := Native.Check_Drive
        (User, Diagnostic, Password, Remote_Path => To_String (Remote), Destination => To_String (Local),
         Action => (if Compare then Native.Verify_File else Native.Read_Only), Report => Report'Access,
         Source => Source);
      CryptoLib.Secure_Wipe.Wipe (Password'Address, Password'Length);
      Require (Status = Proton_Drive.SDK_Ok, "Drive verification failed (" & Status'Image & ").");
      if Compare then
         Require (Report.Outcome = Native.Content_Matched and then Length (Report.Revision_ID) > 0,
                  "Drive did not confirm a matching revision.");
         Put_Line ("Remote revision verified against the independent local file.");
      else
         Put_Line ("My Files keys and root verified.");
      end if;
   exception
      when others =>
         CryptoLib.Secure_Wipe.Wipe (Password'Address, Password'Length);
         raise;
   end Check_Content;

   Result : Proton_Drive.SDK_Status;
begin
   if CLI.Argument_Count = 1 and then CLI.Argument (1) = "--help" then
      Usage;
      return;
   end if;
   Parse;
   Require (Hostkit.Descriptors.Is_Terminal (Hostkit.Descriptors.Standard_Input),
            "Interactive terminal required. No login attempted.");
   Put_Line ("Live Proton sign-in. Use a disposable account.");
   Result := Native.Login
     (Backup.Proton_Secret ("Proton username"), Backup.Proton_Secret'Access, User, Diagnostic, Required, Used'Access);
   Require (Result = Proton_Drive.SDK_Ok, "Proton login failed (" & Result'Image & ").");
   Active := True;
   Put_Line ("Security key accepted " & Used.Security_Key'Image & ", CAPTCHA accepted " & Used.Captcha'Image);
   Require (not Required.Security_Key or else Used.Security_Key, "Required security key was not exercised.");
   Require (not Required.Captcha or else Used.Captcha, "Required CAPTCHA was not exercised.");
   Check_Content;
   Sign_Out;
exception
   when Invalid_Arguments =>
      Usage;
      CLI.Set_Exit_Status (CLI.Failure);
   when Check_Failed =>
      Sign_Out;
      CLI.Set_Exit_Status (CLI.Failure);
   when others =>
      Sign_Out;
      Put_Line (Standard_Error, "Live Proton test stopped. Check the terminal, account and connection.");
      CLI.Set_Exit_Status (CLI.Failure);
end Backup_Proton_Live_Tests;
