with Ada.Streams.Stream_IO;
with GNAT.OS_Lib;
with Ada.Directories;
with Ada.Environment_Variables;
with Backup.Platform;
with Backup.Proton_Trees;
with CryptoLib.Hashes;
with Http_Client.Auth;
with Http_Client.Headers;
with Http_Client.Errors;
with Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Proton_Drive.OpenPGP;
with Ada.Streams;
with Ada.Text_IO;
with CryptoLib.Random;
with Proton_Drive.SRP;
with Proton_Drive.Accounts;
with Ada.Strings.Unbounded;
with Ada.Strings.Fixed;
with Hostkit.Fs;
with Hostkit.Locks;
with Hostkit.Metadata;
with Project_Tools.Files;

procedure Backup_Proton_Native_Tests is
   --  Interoperability data from ProtonMail/go-srp, srp_test.go TestSRPauth.
   --  Pattern is the public test's math/rand seed 42 byte stream.
   --  Disposable OpenPGP.js 6.3 Curve25519Legacy interoperability fixture.
   function Ch (Code : Natural) return Character is (Character'Val (Code));
   Content_Packet : constant String :=
     "wV4DUAsaX3Y7kUcSAQdA0ZYq/dvPMl56IZrsmfZvpj5C7pXH2xZz9CbFIfdykwEwNapC" &
     "BIMyqhB5wSRV42Z4JDTb5Gas++80zpVZWp9GbGE660m+RK3m73tyM55r54WA";
   Content_Signature : constant String :=
     "-----BEGIN PGP SIGNATURE-----" & ASCII.LF &
     "" & ASCII.LF &
     "wrsEABYKAG0Fgms1ZU4JED/THWRGlzGGRRQAAAAAABwAIHNhbHRAbm90YXRp" & ASCII.LF &
     "b25zLm9wZW5wZ3Bqcy5vcmfMB/9LZ8xZ0+d5QBXeZ6+Djfx+fcVPyI2l0L33" & ASCII.LF &
     "fh2MpxYhBOxGmheOyrEy2XS3rD/THWRGlzGGAAC6WwD9FIzXiXK1IbzJ11a1" & ASCII.LF &
     "Qt5m/pb9mNyzCA6V5Ab8+74ZWhgBAP06scOv7aWZwNcTKVGXZigOb7qgPtxN" & ASCII.LF &
     "AqYUUYHTDVwP" & ASCII.LF &
     "=+VqB" & ASCII.LF &
     "-----END PGP SIGNATURE-----" & ASCII.LF;
   Cipher_0 : constant String :=
     Ch (210) & Ch (55) & Ch (1) & Ch (159) & Ch (97) & Ch (143) & Ch (111) & Ch (158) & Ch (100) &
     Ch (95) & Ch (194) & Ch (73) & Ch (13) & Ch (226) & Ch (82) & Ch (248) & Ch (245) & Ch (56) &
     Ch (104) & Ch (203) & Ch (54) & Ch (89) & Ch (28) & Ch (180) & Ch (143) & Ch (129) & Ch (88) &
     Ch (137) & Ch (213) & Ch (156) & Ch (100) & Ch (127) & Ch (83) & Ch (193) & Ch (166) & Ch (169) &
     Ch (138) & Ch (118) & Ch (136) & Ch (8) & Ch (237) & Ch (2) & Ch (84) & Ch (210) & Ch (29) &
     Ch (150) & Ch (253) & Ch (155) & Ch (227) & Ch (32) & Ch (124) & Ch (52) & Ch (205) & Ch (208) &
     Ch (153) & Ch (227) & Ch (50);
   Hash_0 : constant String :=
     "QwhPepghpgeqqpFoRf3m3/xgzt+8BSqlV3OAPNAjYeY=";
   Cipher_1 : constant String :=
     Ch (210) & Ch (60) & Ch (1) & Ch (56) & Ch (172) & Ch (238) & Ch (146) & Ch (129) & Ch (55) &
     Ch (155) & Ch (174) & Ch (119) & Ch (123) & Ch (200) & Ch (91) & Ch (99) & Ch (250) & Ch (88) &
     Ch (160) & Ch (157) & Ch (116) & Ch (25) & Ch (161) & Ch (191) & Ch (56) & Ch (41) & Ch (116) &
     Ch (184) & Ch (175) & Ch (51) & Ch (24) & Ch (196) & Ch (179) & Ch (150) & Ch (198) & Ch (185) &
     Ch (52) & Ch (110) & Ch (204) & Ch (85) & Ch (186) & Ch (105) & Ch (73) & Ch (27) & Ch (251) &
     Ch (28) & Ch (168) & Ch (17) & Ch (35) & Ch (13) & Ch (136) & Ch (239) & Ch (165) & Ch (127) &
     Ch (174) & Ch (255) & Ch (67) & Ch (42) & Ch (149) & Ch (75) & Ch (203) & Ch (58);
   Hash_1 : constant String :=
     "zBScPeTILacm3bw0WeHvQfrRP1IXUJk8o5tI9YVMygk=";
   Manifest_Signature : constant String :=
     "-----BEGIN PGP SIGNATURE-----" & ASCII.LF &
     "" & ASCII.LF &
     "wrsEABYKAG0Fgms1ZU4JED/THWRGlzGGRRQAAAAAABwAIHNhbHRAbm90YXRp" & ASCII.LF &
     "b25zLm9wZW5wZ3Bqcy5vcmckS3klCuY6lo9HWiZ/5V0vmRY7XIh6kEyKR+Cx" & ASCII.LF &
     "eYCo+BYhBOxGmheOyrEy2XS3rD/THWRGlzGGAACZAAEA6ABipI5IkQvRQMLR" & ASCII.LF &
     "B/75Vo6jWL3FeP7cRKTfwdKEzHoA/Axwt7MofPv6vP/+4lyxs1gHYkqQjn1u" & ASCII.LF &
     "Op7HHCX9UkcA" & ASCII.LF &
     "=yFIR" & ASCII.LF &
     "-----END PGP SIGNATURE-----" & ASCII.LF;
   Key_Armor : constant String :=
     "-----BEGIN PGP PRIVATE KEY BLOCK-----" & ASCII.LF &
     "" & ASCII.LF &
     "xYYEazVhKRYJKwYBBAHaRw8BAQdAR3WWj2ACzUO+G3vN5nWkjISKQ246yKE8" & ASCII.LF &
     "kytWSzLDLBH+CQMIxJTzZoa2ggZgE1GjpbRvSws7IhVpC9JpgMM+G2QJIV/8" & ASCII.LF &
     "3KpZ8eglUelcWHB+q3d7MFyouhV2puTcRIZUp2WjbKurgaBMdAugvwg4AjMb" & ASCII.LF &
     "NM0hT2ZmbGluZSA8Zml4dHVyZUBleGFtcGxlLmludmFsaWQ+wsATBBMWCgCF" & ASCII.LF &
     "BYJrNWEpAwsJBwkQP9MdZEaXMYZFFAAAAAAAHAAgc2FsdEBub3RhdGlvbnMu" & ASCII.LF &
     "b3BlbnBncGpzLm9yZxU/gaMzjAd0zSgkNY/sIUamRYTE84JSj7aoIBBKHMNZ" & ASCII.LF &
     "BRUKCA4MBBYAAgECGQECmwMCHgEWIQTsRpoXjsqxMtl0t6w/0x1kRpcxhgAA" & ASCII.LF &
     "rE8A/2yQDaeimwEmWtn2PBtFmsZOv/P5Fqe6gw9/3TcQ4L/RAQDA7QT2SuBT" & ASCII.LF &
     "RZKgoYr5FUqrKnWzcMnP7USclSPkysHiBMeLBGs1YSkSCisGAQQBl1UBBQEB" & ASCII.LF &
     "B0AH0XcrYEDlTTVM7Imvsp8prn6iSsUryJ51Tb66r8ZIbgMBCAf+CQMI68Xz" & ASCII.LF &
     "2QKa03ZgCK3Z67KfHiUM8u3dbH5oPOOzW+h/go/LKjN6InOTxrSTtCD+v9gZ" & ASCII.LF &
     "PU9nmOPi/F/OTGanqXITzG0Ow2TSRKsfhwsvT9pk6cK+BBgWCgBwBYJrNWEp" & ASCII.LF &
     "CRA/0x1kRpcxhkUUAAAAAAAcACBzYWx0QG5vdGF0aW9ucy5vcGVucGdwanMu" & ASCII.LF &
     "b3JnOn4FWc+cLn2wwP+GrAb/LwnwMZf6xo7l6s+Z1ffLrM4CmwwWIQTsRpoX" & ASCII.LF &
     "jsqxMtl0t6w/0x1kRpcxhgAAsV0BAPjKiVU6M3klb51qkX3Myuq6vK1qFkAO" & ASCII.LF &
     "44L4FjMKqfV0AQCgu09dLfZNsCypzDM49WOqrR6q72KBNH22XUffhGxJDg==" & ASCII.LF &
     "=YYrX" & ASCII.LF &
     "-----END PGP PRIVATE KEY BLOCK-----";
   Token_Armor : constant String :=
     "-----BEGIN PGP MESSAGE-----" & ASCII.LF &
     "" & ASCII.LF &
     "wV4DUAsaX3Y7kUcSAQdAOniqwhxklQDV+xJ5qopjqfpd2sWiI6W7t2QaMlfk" & ASCII.LF &
     "MmgwQWXKVvFyxx/7/ZCX63KDGZvR2HRlBfqIoIPlrXoJPnJerqdwc2LFI9H6" & ASCII.LF &
     "7pGKhRIa0kYBSq+tRCW7tIOaoTRp1SkLsUvNtZzFVUA/dGBq5T2dJp69Uqa5" & ASCII.LF &
     "VFQvSnLnw1Q2oE+5OwoC+gEAX340I2xP7bTvPXdzicUJ" & ASCII.LF &
     "=w0Wi" & ASCII.LF &
     "-----END PGP MESSAGE-----";
   Hash_Armor : constant String :=
     "-----BEGIN PGP MESSAGE-----" & ASCII.LF &
     "" & ASCII.LF &
     "wV4DUAsaX3Y7kUcSAQdA05spNlBqBaF+MNQuxeEm81n+5/C1dVkHWDoE64VE" & ASCII.LF &
     "vykw2s4Gif3aJKN7gWU7Ale+08P86U6ZjbebPnJ+K4YAb6w20rzRssI/Sakq" & ASCII.LF &
     "Q8/OW0j90sBUASVyqsMP0R0jVNqfaq4B+cKAJQkTJNrOxfx77y80zuLqTotb" & ASCII.LF &
     "1Vv2tXlk/BT9+Kg+LAqJV0bu6LC9KxtqQFHOfG+fRseXbgUwjGfHrdaJmInb" & ASCII.LF &
     "WAJUoFg/lgTjR1ugiNGmLgMCWbYhKcRpsiVhGaLervWlnasJRmYE+f0mVlLS" & ASCII.LF &
     "o6AX7jYcvwolXRfM+ZCy1AwOI3/weit9cc5ekTk54sLf2bLbhuXcD4swHUmR" & ASCII.LF &
     "yGrv/gbLqmJZTtnAoYpvLKVPy492zFdAR6SiswbSZrB5VOko2AWQUVBHqN/U" & ASCII.LF &
     "h+dBhZywDPdr6fz/gtKHWCV8w+hjXl1XW0+b/1+FOgAXKLbIr79w/XTBwqYX" & ASCII.LF &
     "0HEJfF9c0OEf/r7zBO8f" & ASCII.LF &
     "=cVeK" & ASCII.LF &
     "-----END PGP MESSAGE-----" & ASCII.LF;
   Sig_Armor : constant String :=
     "-----BEGIN PGP SIGNATURE-----" & ASCII.LF &
     "" & ASCII.LF &
     "wrsEARYKAG0Fgms1YcgJED/THWRGlzGGRRQAAAAAABwAIHNhbHRAbm90YXRp" & ASCII.LF &
     "b25zLm9wZW5wZ3Bqcy5vcmdC58/8U/hfMW5bFScY3WoUVYXuUKkvxFgUYf+B" & ASCII.LF &
     "WmptZBYhBOxGmheOyrEy2XS3rD/THWRGlzGGAAAuEAEAwvAMuYzQTPO0qCYi" & ASCII.LF &
     "MRrWh0Xt6kOjRiv/LKyT6kAT2p0A/1k+3fW5dPa6Q4SKiTOqOs1e1orgv6nW" & ASCII.LF &
     "JuRXrXQI8xkA" & ASCII.LF &
     "=k9LU" & ASCII.LF &
     "-----END PGP SIGNATURE-----";
   Child_Armor : constant String :=
     "-----BEGIN PGP PRIVATE KEY BLOCK-----" & ASCII.LF &
     "" & ASCII.LF &
     "xYYEazVhKRYJKwYBBAHaRw8BAQdAR3WWj2ACzUO+G3vN5nWkjISKQ246yKE8" & ASCII.LF &
     "kytWSzLDLBH+CQMIDJpHf/SinCJg5zfH8drNQIMTAYR78C/hZERWgkVmd1Xf" & ASCII.LF &
     "Fvo3dXRM3QhR3guF/HXT+z+nfKWogkMwf14I+VqQNot2SPVFobhz4mXx+/8d" & ASCII.LF &
     "680hT2ZmbGluZSA8Zml4dHVyZUBleGFtcGxlLmludmFsaWQ+wsATBBMWCgCF" & ASCII.LF &
     "BYJrNWEpAwsJBwkQP9MdZEaXMYZFFAAAAAAAHAAgc2FsdEBub3RhdGlvbnMu" & ASCII.LF &
     "b3BlbnBncGpzLm9yZxU/gaMzjAd0zSgkNY/sIUamRYTE84JSj7aoIBBKHMNZ" & ASCII.LF &
     "BRUKCA4MBBYAAgECGQECmwMCHgEWIQTsRpoXjsqxMtl0t6w/0x1kRpcxhgAA" & ASCII.LF &
     "rE8A/2yQDaeimwEmWtn2PBtFmsZOv/P5Fqe6gw9/3TcQ4L/RAQDA7QT2SuBT" & ASCII.LF &
     "RZKgoYr5FUqrKnWzcMnP7USclSPkysHiBMeLBGs1YSkSCisGAQQBl1UBBQEB" & ASCII.LF &
     "B0AH0XcrYEDlTTVM7Imvsp8prn6iSsUryJ51Tb66r8ZIbgMBCAf+CQMIhe3W" & ASCII.LF &
     "ZnUiPu9gS5ZAhL3HmNDNzr0ru/Yery9qH1IqkG775FVHxTczNQvg7kYuzo29" & ASCII.LF &
     "Qt0lLfTfTXafMIWgAG6gGUL8qh5ZTOa9NQqoRLxQ0MK+BBgWCgBwBYJrNWEp" & ASCII.LF &
     "CRA/0x1kRpcxhkUUAAAAAAAcACBzYWx0QG5vdGF0aW9ucy5vcGVucGdwanMu" & ASCII.LF &
     "b3JnOn4FWc+cLn2wwP+GrAb/LwnwMZf6xo7l6s+Z1ffLrM4CmwwWIQTsRpoX" & ASCII.LF &
     "jsqxMtl0t6w/0x1kRpcxhgAAsV0BAPjKiVU6M3klb51qkX3Myuq6vK1qFkAO" & ASCII.LF &
     "44L4FjMKqfV0AQCgu09dLfZNsCypzDM49WOqrR6q72KBNH22XUffhGxJDg==" & ASCII.LF &
     "=Rj+c" & ASCII.LF &
     "-----END PGP PRIVATE KEY BLOCK-----";
   package SRP renames Proton_Drive.SRP;
   Pattern : constant Ada.Streams.Stream_Element_Array :=
     [83, 140, 127, 150, 177, 100, 191, 27, 151, 187, 159, 75, 180, 114, 232, 159, 91, 20,
      132, 242, 82, 9, 201, 217, 52, 62, 146, 186, 9, 221, 157, 82, 223, 215, 155, 77,
      118, 66, 155, 97, 122, 12, 159, 159, 13, 59, 165, 91, 12, 192, 214, 20, 76, 136,
      133, 53, 132, 26, 203, 224, 112, 155, 7, 88, 8, 63, 97, 211, 117, 188, 2, 180,
      29, 244, 249, 25, 41, 225, 143, 218, 158, 111, 130, 229, 78, 116, 142, 129, 231, 158,
      75, 189, 111, 227, 76, 220, 186, 132, 62, 232, 214, 62, 140, 79, 254, 28, 235, 234,
      84, 109, 143, 172, 19, 221, 26, 172, 4, 206, 46, 162, 135, 124, 85, 121, 207, 162,
      199, 142, 27, 11, 175, 174, 136, 27, 130, 167, 81, 16, 138, 66, 237, 60, 144, 60,
      170, 67, 70, 90, 120, 98, 6, 22, 151, 138, 237, 12, 227, 198, 196, 243, 174, 123,
      195, 224, 73, 91, 87, 18, 254, 253, 190, 12, 16, 40, 135, 225, 0, 218, 205, 45,
      136, 95, 105, 44, 182, 7, 218, 0, 161, 28, 28, 112, 113, 231, 150, 162, 220, 45,
      194, 90, 91, 116, 178, 225, 41, 112, 94, 39, 63, 5, 201, 35, 38, 130, 142, 43,
      5, 110, 56, 23, 101, 142, 16, 97, 73, 137, 71, 253, 243, 68, 65, 14, 212, 193,
      22, 2, 63, 168, 227, 87, 107, 111, 237, 39, 255, 137, 116, 186, 192, 202, 253, 154,
      208, 86, 146, 177];
   Modulus : constant String :=
     "-----BEGIN PGP SIGNED MESSAGE-----" & ASCII.LF &
     "Hash: SHA256" & ASCII.LF &
     "" & ASCII.LF &
     "W2z5HBi8RvsfYzZTS7qBaUxxPhsfHJFZpu3Kd6s1JafNrCCH9rfvPLrfuqocxWPgWDH2R8neK7PkNv" &
     "jxto9TStuY5z7jAzWRvFWN9cQhAKkdWgy0JY6ywVn22+HFpF4cYesHrqFIKUPDMSSIlWjBVmEJZ/Mu" &
     "sD44ZT29xcPrOqeZvwtCffKtGAIjLYPZIEbZKnDM1Dm3q2K/xS5h+xdhjnndhsrkwm9U9oyA2wxzSX" &
     "FL+pdfj2fOdRwuR5nW0J2NFrq3kJjkRmpO/Genq1UW+TEknIWAb6VzJJJA244K/H8cnSx2+nSNZO3b" &
     "bo6Ys228ruV9A8m6DhxmS+bihN3ttQ==" & ASCII.LF &
     "-----BEGIN PGP SIGNATURE-----" & ASCII.LF &
     "Version: ProtonMail" & ASCII.LF &
     "Comment: https://protonmail.com" & ASCII.LF &
     "" & ASCII.LF &
     "wl4EARYIABAFAlwB1j0JEDUFhcTpUY8mAAD8CgEAnsFnF4cF0uSHKkXa1GIa" & ASCII.LF &
     "GO86yMV4zDZEZcDSJo0fgr8A/AlupGN9EdHlsrZLmTA1vhIx+rOgxdEff28N" & ASCII.LF &
     "kvNM7qIK" & ASCII.LF &
     "=q6vu" & ASCII.LF &
     "-----END PGP SIGNATURE-----";
   Server : constant String :=
     "l13IQSVFBEV0ZZREuRQ4ZgP6OpGiIfIjbSDYQG3Yp39FkT2B/k3n1ZhwqrAdy+qvPPFq/le0b7UDta" &
     "yoX4aOTJihoRvifas8Hr3icd9nAHqd0TUBbkZkT6Iy6UpzmirCXQtEhvGQIdOLuwvy+vZWh24G2ahB" &
     "M75dAqwkP961EJMh67/I5PA5hJdQZjdPT5luCyVa7BS1d9ZdmuR0/VCjUOdJbYjgtIH7BQoZs+Kacj" &
     "hUN8gybu+fsycvTK3eC+9mCN2Y6GdsuCMuR3pFB0RF9eKae7cA6RbJfF1bjm0nNfWLXzgKguKBOeF3" &
     "GEAsnCgK68q82/pq9etiUDizUlUBcA==";
   Client_Proof : constant String :=
     "Qb+1+jEqHRqpJ3nEJX2FEj0kXgCIWHngO0eT4R2Idkwke/ceCIUmQa0RfTYU53ybO1AVergtb7N0W/" &
     "3bathdHT9FAHhy0vDGQDg/yPnuUneqV76NuU+pQHnO83gcjmZjDq/zvRRSD7dtIORRK97xhdR9W9bG" &
     "5XRGr2c9Zev40YVcXgUiNUG/0zHSKQfEhUpMKxdauKtGC+dZnZzU6xaU0qvulYEsraawurRf0b1VXw" &
     "ohM6KE52Fj5xlS2FWZ3Mg0WIOC5KW5ziI6QirEUDK2pH/Rxvu4HcW9aMuppUmHk9Bm6kdg99o3vl0G" &
     "7OgmEI7y6iyEYmXqH44XGORJ2sDMxQ==";
   Server_Proof : constant String :=
     "SLCSIClioSAtozauZZzcJuVPyY+MjnxfJSgEe9y6RafgjlPqnhQTZclRKPGsEhxVyWan7PIzhL+frP" &
     "yZNaE1QaV5zbqz1yf9RXpGyTjZwU3FuVCJpkhp6iiCK3Wd2SemxawFXC06dgAdJ7I3HKvfkXeMANOU" &
     "Uh5ofjnJtXg42OGp4x1lKoFcH+IbB/CvRNQCmRTyhOiBJmZyUFwxHXLT/h+PlD0XSehcyybIIBIssc" &
     "Q7ZPVPxQw4BqlqoYzTjjXPJxLxeQUQm2g9bPzT+izuR0VOPDtjt+dXrWny90k2nzS0Bs2YvNIqbJn1" &
     "aQwFZr42p/O1I9n5S3mYtMgGk/7b1g==";
   Proofs : SRP.Proofs;
   Random : CryptoLib.Random.Random_Source;
   Bad : String := Modulus;
   use Ada.Strings.Unbounded;
   use type Proton_Drive.SDK_Status;
   use type Proton_Drive.Accounts.Endpoint;
   package Accounts renames Proton_Drive.Accounts;
   Calls : Natural := 0;
   Listed : Natural := 0;
   type Storage_Plan is (Unreported, Shared, Split, Over_Limit, Incomplete, Negative, Wrong_User);
   Plan : Storage_Plan := Unreported;
   type History_Mode is (Current, Former, Previous, Draft_Only, Substituted, Other_Signer, Duplicate);
   History : History_Mode := Current;
   Building_Path, Wrong_Parent : Boolean := False;
   Created_Folders : Natural := 0;
   Folder_Metadata : array (1 .. 2) of Unbounded_String;
   type Logout_Scenario is (Confirmed, Refused, Expired, Changed);
   Logout_Mode : Logout_Scenario := Confirmed;
   Sign_Outs : Natural := 0;
   type Expiry_Case is (Normal, Renew, Reject_Retry, Foreign_User);
   Expiry : Expiry_Case := Normal;
   Expiring : Accounts.Endpoint := Accounts.Links;
   Attempts, Rotations : Natural := 0;
   Original_Body, Original_Path : Unbounded_String;
   function Expected_Access return String is
     (if Expiry /= Normal and then Rotations > 0 then "fresh" else "rotated");
   Changed_Path, Replace_Pin, Replace_Part : Unbounded_String;
   Swap_Path : Unbounded_String;
   Swap_On : Accounts.Endpoint := Accounts.Storage;

   procedure Stamp (Path : String) is
   begin
      pragma Assert (Hostkit.Metadata.Set_File_Times (Path, 1_700_000_000, 1_700_000_000));
   end Stamp;

   --  Preserve size and modification time while changing the local file identity.
   procedure Swap_Archive (Path : String) is
      Data : String := Project_Tools.Files.Read_Raw_File (Path);
   begin
      Data (1) := (if Data (1) = 'Y' then 'Z' else 'Y');
      Ada.Directories.Rename (Path, Path & ".original");
      Project_Tools.Files.Write_Raw_File (Path, Data);
      Stamp (Path);
      Ada.Directories.Delete_File (Path & ".original");
   end Swap_Archive;

   Fail_Nested_Page, Folder_Cycle : Boolean := False;
   Cycle_Requests : Natural := 0;
   Corrupt : Boolean := False;
   type Scenario is (Listing, Good, Bad_Manifest, Bad_Block, Bad_Renewal, Bad_URL,
                     Writing, Mismatch, Bad_Readback, Trashing, Wrong_Link,
                     Lost_Block_ACK, Bad_Prefix, Lost_Commit_ACK, Already_Committed, Resume_Draft, Large_Archive);
   Revising, Conflict, Stale : Boolean := False;
   Revision_Drafts : Natural := 0;
   Large_Block_Seen : Boolean := False;
   Trash_Calls : Natural := 0;
   Mode : Scenario := Listing;
   Parallel_Test : Boolean := False;
   Storage_Calls : Natural := 0;
   Uploaded : array (1 .. 2) of Unbounded_String;
   Uploaded_Count, Commits, Reads : Natural := 0;
   type Readback_Renewal is
     (No_Renewal, Renew_Read, Changed_Hash, Changed_State, Changed_Revision, Changed_Index, Foreign_URL, Reject_Again);
   Renewal : Readback_Renewal := No_Renewal;
   Renewals, Renewed_Reads : Natural := 0;
   Drafts, Sends, Revisions : Natural := 0;
   Sent_Packet, Sent_Manifest : Unbounded_String;

   function Block_Hash (Data : Unbounded_String) return String is
      use Ada.Streams;
      Bytes : Stream_Element_Array (1 .. Stream_Element_Offset (Length (Data)));
      Result : String (1 .. 32);
   begin
      for I in Bytes'Range loop
         Bytes (I) := Character'Pos (Element (Data, Positive (I)));
      end loop;
      declare
         Digest : constant CryptoLib.Hashes.SHA256_Digest := CryptoLib.Hashes.SHA256 (Bytes);
      begin
         for I in Result'Range loop
            Result (I) := Character'Val (Digest (I));
         end loop;
      end;
      return Http_Client.Auth.Base64_Encode (Result);
   end Block_Hash;
   procedure Visit (Name : String; Folder : Boolean) is
   begin
      pragma Assert (Name = "offline-folder-hash-key" and then Folder);
      Listed := Listed + 1;
   end Visit;
   function Secret (Label : String) return String is
     (if Label = "Proton password" then "abc123" else "123456");

   function Exchange
     (Operation : Accounts.Endpoint;
      Session : Proton_Drive.Session_Info;
      Payload : String;
      Response : out Unbounded_String;
      Diagnostic : out Unbounded_String;
      Resource : String := "") return Proton_Drive.SDK_Status
   is
      use Ada.Strings.Fixed;
      Upload_ID : constant String := (if Revising then "abc" else "file");
      Revision_Path : constant String := "v/files/" & Upload_ID & "/revisions/rev";
      Requested : constant String := (if History in Current | Former then "r" else "old");
      File_Path : constant String := "v/files/abc/revisions/" & Requested;
      Version_Fields : constant String :=
        """ID"":""" & (if History = Substituted then "r" else Requested) & """,""State"":"
        & (case History is when Current => "1", when Draft_Only => "0", when others => "2")
        & ",""SignatureEmail"":""" & (if History = Other_Signer then "b" else "a") & "@example.com"",";
      Doc : Jsonlib.Documents.Document;
      Error : Jsonlib.Errors.Error_Info;
      function Field (Name : String) return String is (Doc.As_String (Doc.Member (Doc.Root, Name)));
      function Escaped (Value : String := Modulus) return String is
         Text : Unbounded_String;
      begin
         for C of Value loop
            if C = ASCII.LF then
               Append (Text, "\n");
            else
               Append (Text, C);
            end if;
         end loop;
         return To_String (Text);
      end Escaped;
   begin
      if Parallel_Test and then Operation = Accounts.Storage and then Payload = "two" then
         Response := Null_Unbounded_String;
         Diagnostic := Null_Unbounded_String;
         if Mode = Bad_Block then
            Response := To_Unbounded_String (Cipher_0);
            return Proton_Drive.SDK_Ok;
         end if;
         return Proton_Drive.SDK_Provider_Missing;
      end if;
      Calls := Calls + 1;
      if Length (Swap_Path) > 0 and then Operation = Swap_On then
         Swap_Archive (To_String (Swap_Path));
         Swap_Path := Null_Unbounded_String;
      end if;
      Diagnostic := Null_Unbounded_String;
      Response := Null_Unbounded_String;
      if Operation in Accounts.Send_Block | Accounts.Storage then
         pragma Assert (Length (Session.UID) = 0 and then Length (Session.Refresh_Token) = 0);
      elsif Expiry /= Normal and then Operation /= Accounts.Rotate then
         pragma Assert (Session.Access_Token = Expected_Access);
      end if;
      if Expiry /= Normal and then Operation = Expiring then
         Attempts := Attempts + 1;
         if Attempts = 1 then
            Original_Body := To_Unbounded_String (Payload);
            Original_Path := To_Unbounded_String (Resource);
            return Proton_Drive.SDK_Provider_Missing;
         elsif Attempts = 2 then
            pragma Assert (Rotations = 1 and then Payload = Original_Body and then Resource = Original_Path);
            if Expiry = Reject_Retry then
               return Proton_Drive.SDK_Provider_Missing;
            end if;
         end if;
      end if;
      if Operation /= Accounts.Send_Block then
         pragma Assert (Index (Payload, "abc123") = 0);
      end if;
      if Operation in Accounts.Draft | Accounts.Folder_Create | Accounts.Reserve_Block | Accounts.Commit
        | Accounts.Revision_Draft
      then
         Jsonlib.Parsers.Parse (Payload, Doc, Error);
         pragma Assert (not Jsonlib.Errors.Failed (Error) and then Session.Access_Token = Expected_Access);
         pragma Assert (Index (Payload, "nightly.zip") = 0);
      end if;
      case Operation is
         when Accounts.Rename_Link =>
            pragma Assert (Resource = "v/links/abc/rename" and then Index (Payload, "renamed.zip") = 0);
            pragma Assert (Index (Payload, """OriginalHash""") > 0);
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Trash_Link | Accounts.Restore_Link | Accounts.Move_Link =>
            if Operation = Accounts.Move_Link then
               pragma Assert (Resource = "v/links/move-multiple" and then Index (Payload, "renamed.zip") = 0);
               pragma Assert (Index (Payload, """NodePassphraseSignature""") > 0);
            else
               pragma Assert (Resource = (if Operation = Accounts.Trash_Link then "v/trash_multiple"
                              else "v/trash/restore_multiple") and then Payload = "{""LinkIDs"":[""abc""]}");
            end if;
            Trash_Calls := Trash_Calls + 1;
            Response := To_Unbounded_String
              ("{""Code"":1001,""Responses"":[{""LinkID"":""" & (if Mode = Wrong_Link then "xyz" else "abc")
               & """,""Response"":{""Code"":1000}}]}");
         when Accounts.Folder_Create =>
            if Building_Path then
               Created_Folders := Created_Folders + 1;
               declare
                  ID : constant String := (if Created_Folders = 1 then "parent" else "child");
                  Parent : constant String := Field ("ParentLinkID");
               begin
                  pragma Assert (Resource = "v/folders" and then Parent = (if ID = "parent" then "l" else "parent"));
                  pragma Assert (Index (Payload, "nightly backups") = 0);
                  Folder_Metadata (Created_Folders) := To_Unbounded_String
                    ("{""Code"":1000,""Links"":[{""Link"":{""LinkID"":""" & ID & """,""ParentLinkID"":"""
                     & Parent & """,""Type"":1,""SignatureEmail"":""" & Field ("SignatureEmail")
                     & """,""Name"":""" & Escaped (Field ("Name")) & """,""NameHash"":""" & Field ("Hash")
                     & """,""NodeKey"":""" & Escaped (Field ("NodeKey"))
                     & """,""NodePassphrase"":""" & Escaped (Field ("NodePassphrase"))
                     & """,""NodePassphraseSignature"":""" & Escaped (Field ("NodePassphraseSignature"))
                     & """},""Folder"":{""NodeHashKey"":""" & Escaped (Field ("NodeHashKey")) & """}}]}");
                  Response := To_Unbounded_String ("{""Code"":1000,""Folder"":{""ID"":""" & ID & """}}");
                  return Proton_Drive.SDK_Ok;
               end;
            end if;
            pragma Assert (Resource = "v/folders" and then Field ("ParentLinkID") = "l");
            pragma Assert (Index (Field ("NodeHashKey"), "BEGIN PGP MESSAGE") > 0);
            Response := To_Unbounded_String ("{""Code"":1000,""Folder"":{""ID"":""new""}}");
         when Accounts.Revision_Draft =>
            if Mode = Good then
               Mode := Writing;
            end if;
            Revision_Drafts := Revision_Drafts + 1;
            pragma Assert (Revising and then Resource = "v/files/abc/revisions");
            pragma Assert (Field ("CurrentRevisionID") = "r" and then Index (Payload, "NodeKey") = 0);
            if Conflict then
               return Proton_Drive.SDK_HTTP_Failed;
            end if;
            Sent_Packet := To_Unbounded_String (Content_Packet);
            Uploaded_Count := 0;
            Response := To_Unbounded_String ("{""Code"":1000,""Revision"":{""ID"":""rev""}}");
         when Accounts.Draft =>
            pragma Assert (not Revising);
            Drafts := Drafts + 1;
            if Conflict then
               return Proton_Drive.SDK_HTTP_Failed;
            end if;
            pragma Assert (Resource = "v/files" and then Field ("ParentLinkID") =
                           (if Building_Path then "child" else "l"));
            pragma Assert (Index (Field ("NodeKey"), "BEGIN PGP PRIVATE KEY") > 0);
            Sent_Packet := To_Unbounded_String (Field ("ContentKeyPacket"));
            Uploaded_Count := 0;
            Response := To_Unbounded_String ("{""Code"":1000,""File"":{""ID"":""file"",""RevisionID"":""rev""}}");
         when Accounts.Verification =>
            pragma Assert (Resource = "v/links/" & Upload_ID & "/revisions/rev/verification");
            Response := To_Unbounded_String
              ("{""Code"":1000,""VerificationCode"":""AQIDBA=="",""ContentKeyPacket"":"""
               & (if Mode = Mismatch then Content_Packet else To_String (Sent_Packet)) & """}");
         when Accounts.Reserve_Block =>
            pragma Assert (Field ("LinkID") = Upload_ID and then Field ("RevisionID") = "rev");
            Response := To_Unbounded_String
              ("{""Code"":1000,""UploadLinks"":[{""Index"":" & (if Uploaded_Count = 0 then "1" else "2")
               & ",""BareURL"":""https://storage.proton.me/new"",""Token"":""upload-token""}]}");
         when Accounts.Send_Block =>
            Sends := Sends + 1;
            pragma Assert (Length (Session.UID) = 0 and then Session.Access_Token = "upload-token");
            pragma Assert (Resource = "https://storage.proton.me/new" and then Payload (Payload'First) = Ch (210));
            if Mode = Large_Archive then
               Large_Block_Seen := Payload'Length = 4_194_304 + 59;
               return Proton_Drive.SDK_HTTP_Failed;
            end if;
            Uploaded_Count := Uploaded_Count + 1;
            Uploaded (Uploaded_Count) := To_Unbounded_String (Payload);
            if Mode = Lost_Block_ACK and then Uploaded_Count = 1 then
               return Proton_Drive.SDK_HTTP_Failed;
            end if;
         when Accounts.Commit =>
            pragma Assert (Resource = Revision_Path and then Uploaded_Count = 2);
            pragma Assert (Index (Field ("XAttr"), "BEGIN PGP MESSAGE") > 0);
            Sent_Manifest := To_Unbounded_String (Field ("ManifestSignature"));
            Commits := Commits + 1;
            if Mode = Lost_Commit_ACK then
               return Proton_Drive.SDK_HTTP_Failed;
            elsif Mode = Resume_Draft then
               Mode := Writing;
            end if;
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Storage =>
            if Length (Replace_Part) /= 0 then
               declare
                  Path : constant String := To_String (Replace_Part);
               begin
                  Ada.Directories.Rename (Path, Path & ".moved");
                  Project_Tools.Files.Write_Raw_File (Path, [1 .. 17 => 'X']);
                  Replace_Part := Null_Unbounded_String;
               end;
            end if;
            if Length (Replace_Pin) /= 0 then
               Project_Tools.Files.Write_Raw_File (To_String (Replace_Pin), "replacement");
               Replace_Pin := Null_Unbounded_String;
            end if;
            if Mode in Writing | Bad_Readback | Bad_Prefix | Lost_Commit_ACK | Already_Committed | Resume_Draft then
               pragma Assert (Length (Session.UID) = 0 and then Length (Session.Access_Token) = 0);
               if Resource = "https://fra-storage.proton.me/retry" then
                  pragma Assert (Payload = "fresh-read");
                  Renewed_Reads := Renewed_Reads + 1;
                  if Renewal = Reject_Again then
                     return Proton_Drive.SDK_Provider_Missing;
                  end if;
               else
                  pragma Assert (Payload = "read-token");
                  if Renewal /= No_Renewal and then Resource = "https://storage.proton.me/1" then
                     return Proton_Drive.SDK_Provider_Missing;
                  end if;
               end if;
               Reads := Reads + 1;
               Response := (if Mode = Bad_Prefix then To_Unbounded_String (Cipher_0)
                            else Uploaded (if Mode = Bad_Readback then 2 else Reads));
               return Proton_Drive.SDK_Ok;
            end if;
            Storage_Calls := Storage_Calls + 1;
            pragma Assert (Length (Session.UID) = 0 and then Length (Session.Access_Token) = 0);
            if Resource = "https://storage.proton.me/1" then
               pragma Assert (Payload = "one");
               Response := To_Unbounded_String (Cipher_0);
            elsif Resource = "https://fra-storage.proton.me/new" then
               pragma Assert (Payload = "renewed" and then Mode = Good);
               Response := To_Unbounded_String (Cipher_1);
            else
               pragma Assert (Resource = "https://storage.proton.me/2" and then Payload = "two");
               if Mode = Bad_Block then
                  Response := To_Unbounded_String (Cipher_0);
               else
                  return Proton_Drive.SDK_Provider_Missing;
               end if;
            end if;
         when Accounts.Revision =>
            Revisions := Revisions + 1;
            pragma Assert (Session.Access_Token = Expected_Access);
            if Resource = "v/files/abc/revisions" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Revisions"":[{""ID"":""r"",""State"":1,""Size"":4294967297,"
                  & """CreateTime"":1700000000},"
                  & "{""ID"":""draft"",""State"":0},{""ID"":""" & (if History = Duplicate then "r" else "old")
                  & """,""State"":2,""Size"":25,""CreateTime"":null}]}");
            elsif Resource = Revision_Path & "?PageSize=1&FromBlockIndex=1" then
               Renewals := Renewals + 1;
               pragma Assert (Renewal /= No_Renewal and then Renewals = 1);
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Revision"":{""ID"":""" & (if Renewal = Changed_Revision then "other" else "rev")
                  & """,""State"":" & (if Mode = Writing or else Renewal = Changed_State then "1" else "0")
                  & ",""Blocks"":[{""Index"":" & (if Renewal = Changed_Index then "2" else "1")
                  & ",""Hash"":""" & (if Renewal = Changed_Hash then Hash_0 else Block_Hash (Uploaded (1)))
                  & """,""Token"":""fresh-read"",""BareURL"":""https://fra-storage.proton.me"
                  & (if Renewal = Foreign_URL then ".invalid" else "") & "/retry""}]}}");
            elsif Mode in Bad_Prefix | Lost_Commit_ACK | Resume_Draft then
               if Resource = Revision_Path & "?PageSize=100&FromBlockIndex=1" then
                  Reads := 0;
                  Response := To_Unbounded_String
                    ("{""Code"":1000,""Revision"":{""ID"":""rev"",""State"":0,""Blocks"":[{""Index"":1,""Hash"":"""
                     & (if Mode = Bad_Prefix then Hash_0 else Block_Hash (Uploaded (1)))
                     & """,""Token"":""read-token"",""BareURL"":""https://storage.proton.me/1""}]}}");
               else
                  pragma Assert (Resource = Revision_Path & "?PageSize=100&FromBlockIndex=2");
                  Response := To_Unbounded_String
                    ("{""Code"":1000,""Revision"":{""ID"":""rev"",""State"":0,""Blocks"":[]}}");
               end if;
            elsif Resource = Revision_Path & "?PageSize=100&FromBlockIndex=3" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Revision"":{""ID"":""rev"",""State"":1,""Blocks"":[]}}");
            elsif Mode in Writing | Bad_Readback | Already_Committed then
               pragma Assert (Resource = Revision_Path & "?PageSize=100&FromBlockIndex=1");
               Reads := 0;
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Revision"":{""ID"":""rev"",""State"":1,""ManifestSignature"":"""
                  & Escaped (To_String (Sent_Manifest)) & """,""Blocks"":[{""Index"":1,""Hash"":"""
                  & Block_Hash (Uploaded (1))
                  & """,""Token"":""read-token"",""BareURL"":""https://storage.proton.me/1""},"
                  & "{""Index"":2,""Hash"":""" & Block_Hash (Uploaded (2))
                  & """,""Token"":""read-token"",""BareURL"":""https://storage.proton.me/2""}]}}");
            elsif Resource = File_Path & "?PageSize=1&FromBlockIndex=2" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Revision"":{" & Version_Fields & """Blocks"":[{""Index"":2,""Hash"":"""
                  & (if Mode = Bad_Renewal then Hash_0 else Hash_1)
                  & """,""Token"":""renewed"",""BareURL"":""https://fra-storage.proton.me/new""}]}}");
            elsif Resource = File_Path & "?PageSize=100&FromBlockIndex=1" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Revision"":{" & Version_Fields & """Thumbnails"":[],""ManifestSignature"":"""
                  & Escaped (if Mode = Bad_Manifest then Content_Signature else Manifest_Signature)
                  & """,""Blocks"":[{""Index"":1,""Hash"":""" & Hash_0 & """,""Token"":""one"",""BareURL"":"""
                  & (if Mode = Bad_URL then "https://storage.proton.me.invalid/1" else "https://storage.proton.me/1")
                  & """},{""Index"":2,""Hash"":""" & Hash_1 & """,""Token"":""two"","
                  & """BareURL"":""https://storage.proton.me/2""}]}}");
            else
               pragma Assert (Resource = File_Path & "?PageSize=100&FromBlockIndex=3");
               Response := To_Unbounded_String ("{""Code"":1000,""Revision"":{" & Version_Fields & """Blocks"":[]}}");
            end if;
         when Accounts.Children =>
            if Building_Path and then Resource = "v/folders/child/children" then
               Response := To_Unbounded_String ("{""Code"":1000,""LinkIDs"":[],""More"":false}");
            elsif Building_Path then
               pragma Assert (Resource in "v/folders/l/children" | "v/folders/parent/children");
               Response := To_Unbounded_String
                 ("{""Code"":1000,""LinkIDs"":["
                  & (if Resource = "v/folders/l/children" and then Created_Folders >= 1 then """parent"""
                     elsif Created_Folders = 2 then """child""" else "") & "],""More"":false}");
            elsif Folder_Cycle then
               Cycle_Requests := Cycle_Requests + 1;
               Response := To_Unbounded_String ("{""Code"":1000,""LinkIDs"":[""l""],""More"":false}");
            elsif Resource = "v/folders/l/children" and then Mode = Good then
               Response := To_Unbounded_String ("{""Code"":1000,""LinkIDs"":[""folder""],""More"":false}");
            elsif Resource in "v/folders/l/children" | "v/folders/folder/children" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""LinkIDs"":[""abc""],""More"":true,""AnchorID"":""next""}");
            else
               pragma Assert (Resource in "v/folders/l/children?AnchorID=next"
                              | "v/folders/folder/children?AnchorID=next");
               if Fail_Nested_Page and then Resource = "v/folders/folder/children?AnchorID=next" then
                  return Proton_Drive.SDK_Rate_Limited;
               end if;
               Response := To_Unbounded_String ("{""Code"":1000,""LinkIDs"":[],""More"":false}");
            end if;
         when Accounts.Links =>
            if Building_Path then
               pragma Assert (Resource = "v/links" and then Payload in
                              "{""LinkIDs"":[""parent""]}" | "{""LinkIDs"":[""child""]}");
               Response := Folder_Metadata (if Index (Payload, "parent") > 0 then 1 else 2);
               if Wrong_Parent then
                  declare
                     Pos : constant Positive := Index (To_String (Response), """ParentLinkID"":""l""");
                  begin
                     Replace_Element (Response, Pos + 16, 'x');
                  end;
               end if;
               return Proton_Drive.SDK_Ok;
            end if;
            pragma Assert (Resource = "v/links" and then Payload in
                           "{""LinkIDs"":[""abc""]}" | "{""LinkIDs"":[""folder""]}" | "{""LinkIDs"":[""l""]}");
            Response := To_Unbounded_String
              ("{""Code"":1000,""Links"":[{""Link"":{""LinkID"":"""
               & (if Folder_Cycle then "l"",""ParentLinkID"":""l"",""Type"":1,"
                  elsif Index (Payload, "folder") > 0 then "folder"",""ParentLinkID"":""l"",""Type"":1,"
                  elsif Mode = Good then "abc"",""ParentLinkID"":""folder"",""Type"":2,"
                  elsif Mode = Listing then "abc"",""ParentLinkID"":""l"",""Type"":1,"
                  else "abc"",""ParentLinkID"":""l"",""Type"":2,")
               & """NameSignatureEmail"":""a@example.com"",""Name"":""" & Escaped (Hash_Armor) & """,""NameHash"":"""
               & (if Corrupt then "bad" else "0f8c2e67639a786ceffd01c7f8040ba86defb2d45acf5ef2c00d385eb1a14b17")
               & """,""NodeKey"":""" & Escaped (Child_Armor) & """,""NodePassphrase"":""" & Escaped (Token_Armor)
               & """,""NodePassphraseSignature"":""" & Escaped (Sig_Armor) & """},"
               & """Folder"":{""NodeHashKey"":""" & Escaped (Hash_Armor) & """},""File"":{"
               & """ActiveRevision"":{""RevisionID"":"""
               & (if Stale then "other" elsif Revising and then Mode = Already_Committed then "rev" else "r")
               & """,""SignatureEmail"":""a@example.com""},"
               & """ContentKeyPacket"":""" & Content_Packet & """,""ContentKeyPacketSignature"":"""
               & Escaped (Content_Signature) & """}}]}");
         when Accounts.Challenge =>
            pragma Assert (Calls = 1 and then Length (Session.UID) = 0);
            Response := To_Unbounded_String
              ("{""Code"":1000,""Version"":4,""Salt"":""yKlc5/CvObfoiw=="",""Modulus"":""" & Escaped
               & """,""ServerEphemeral"":""" & Server & """,""SRPSession"":""srp""}");
         when Accounts.Authenticate =>
            pragma Assert (Calls = 2 and then Index (Payload, Client_Proof) > 0);
            Response := To_Unbounded_String
              ("{""Code"":1000,""ServerProof"":""" & Server_Proof
               & """,""UID"":""uid"",""UserID"":""user"",""AccessToken"":""first"",""RefreshToken"":""token"","
               & """2FA"":{""Enabled"":1}}");
         when Accounts.Two_Factor =>
            pragma Assert (Calls = 3 and then Payload = "{""TwoFactorCode"":""123456""}");
            pragma Assert (Session.Access_Token = "first");
            Response := To_Unbounded_String ("{""Code"":1000,""AccessToken"":""second""}");
         when Accounts.My_Files =>
            if Calls = 4 then
               pragma Assert (Session.Access_Token = "second");
               return Proton_Drive.SDK_Provider_Missing;
            end if;
            pragma Assert (Session.Access_Token = "rotated" and then Session.Refresh_Token = "replacement");
            Response := To_Unbounded_String
              ("{""Code"":1000,""Volume"":{""VolumeID"":""v""},""Share"":{""ShareID"":""s"",""AddressID"":""a"","
               & """CreatorEmail"":""a@example.com"",""Key"":""" & Escaped (Child_Armor)
               & """,""Passphrase"":""" & Escaped (Token_Armor) & """,""PassphraseSignature"":"""
               & Escaped (Sig_Armor) & """},""Link"":{""Link"":{""LinkID"":""l"",""SignatureEmail"":""a@example.com"","
               & """NodeKey"":""" & Escaped (Child_Armor) & """,""NodePassphrase"":""" & Escaped (Token_Armor)
               & """,""NodePassphraseSignature"":""" & Escaped (Sig_Armor) & """},"
               & """Folder"":{""NodeHashKey"":""" & Escaped (Hash_Armor) & """}}}");
         when Accounts.User_Keys =>
            pragma Assert (Session.Access_Token = "rotated" and then Payload = "");
            Response := To_Unbounded_String
              ("{""Code"":1000,""User"":{""ID"":""" & (if Plan = Wrong_User then "other" else "user") & ""","
               & (case Plan is
                     when Unreported => "",
                     when Shared | Wrong_User => """MaxSpace"":10737418240,""UsedSpace"":4294967296,",
                     when Split => """MaxBaseSpace"":100,""MaxSpace"":200,""UsedSpace"":199,"
                       & """MaxDriveSpace"":100,""UsedDriveSpace"":25,",
                     when Over_Limit => """MaxSpace"":10,""UsedSpace"":11,",
                     when Incomplete => """MaxBaseSpace"":100,""UsedSpace"":1,""MaxSpace"":200,",
                     when Negative => """MaxSpace"":100,""UsedSpace"":-1,")
               & """Keys"":[{""Primary"":1,""ID"":""k"",""PrivateKey"":"""
               & Escaped (Key_Armor) & """}]}}");
         when Accounts.Key_Salts =>
            Response := To_Unbounded_String
              ("{""Code"":1000,""KeySalts"":[{""ID"":""k"",""KeySalt"":""MDEyMzQ1Njc4OWFiY2RlZg==""}]}");
         when Accounts.Address_Keys =>
            Response := To_Unbounded_String
              ("{""Code"":1000,""Addresses"":[{""ID"":""a"",""Email"":""a@example.com"",""Keys"":[{""Primary"":1,"
               & """PrivateKey"":""" & Escaped (Child_Armor) & """,""Token"":""" & Escaped (Token_Armor)
               & """,""Signature"":""" & Escaped (Sig_Armor) & """}]}]}");
         when Accounts.Rotate =>
            if Expiry /= Normal then
               Rotations := Rotations + 1;
               pragma Assert (Rotations = 1 and then Session.UID = "uid"
                              and then Session.Refresh_Token = "replacement");
               Response := To_Unbounded_String
                 ("{""Code"":1000,""AccessToken"":""fresh"",""RefreshToken"":""next"",""UserID"":"""
                  & (if Expiry = Foreign_User then "different" else "user") & """}");
            elsif Logout_Mode = Expired then
               pragma Assert (Index (Payload, """RefreshToken"":""replacement""") /= 0);
               Response := To_Unbounded_String
                 ("{""Code"":1000,""AccessToken"":""fresh"",""RefreshToken"":""next""}");
            else
               pragma Assert (Calls = 5 and then Index (Payload, """RefreshToken"":""token""") /= 0);
               Response := To_Unbounded_String
                 ("{""Code"":1000,""AccessToken"":""rotated"",""RefreshToken"":""replacement""}");
            end if;
         when Accounts.Sign_Out =>
            Sign_Outs := Sign_Outs + 1;
            pragma Assert (Session.UID = "uid" and then Payload = "" and then Resource = "");
            case Logout_Mode is
               when Refused =>
                  Response := To_Unbounded_String ("{""Code"":1000,""Error"":""denied""}");
                  return Proton_Drive.SDK_Ok;
               when Expired =>
                  pragma Assert (Session.Access_Token = (if Sign_Outs = 1 then "rotated" else "fresh"));
                  return Proton_Drive.SDK_Provider_Missing;
               when Changed =>
                  Project_Tools.Files.Write_Raw_File (To_String (Changed_Path), "other file");
               when Confirmed =>
                  pragma Assert (Session.Access_Token = "fresh" and then Session.Refresh_Token = "next");
            end case;
            Response := To_Unbounded_String ("{""Code"":1000}");
      end case;
      return Proton_Drive.SDK_Ok;
   end Exchange;
   package Mock is new Accounts.Protocol (Exchange, Concurrent_Storage => True);
   Item : Accounts.Account;
   Diagnostic : Unbounded_String;
   procedure Check_Trees is
      package Trees renames Backup.Proton_Trees;
      package Files renames Project_Tools.Files;
      Base : constant String := Hostkit.Fs.Create_Temporary_Directory ("backup-tree-");
      Root : constant String := Base & "/local";
      State : constant String := Base & "/state";
      Session : constant String := Base & "/session";
      Local_File : constant String := Root & "/sub/file.txt";
      Remote_Data, Version : Unbounded_String;
      Totals : Trees.Summary;
      Sent, Received : Natural := 0;
      Unsafe : Boolean := False;
      function Drive
        (Session_Path, Remote_Path, Local : String; Action : Accounts.Drive_Action;
         Diagnostic : out Unbounded_String;
         Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
         Report : access Accounts.Transfer_Report := null; Source : Accounts.Archive_State := Accounts.No_Archive;
         Observe : access procedure (Name, Version : String) := null) return Proton_Drive.SDK_Status
      is
         use type Accounts.Archive_State;
      begin
         Diagnostic := Null_Unbounded_String;
         pragma Assert (Session_Path = Session and then not Resume);
         if Observe /= null then
            pragma Assert (Remote_Path = "tree");
            Observe ("sub", "");
            if Unsafe then
               Observe ("../escape", "bad");
            elsif Length (Version) > 0 then
               Observe ("sub/file.txt", To_String (Version));
            end if;
            return Proton_Drive.SDK_Ok;
         end if;
         pragma Assert (Remote_Path = "tree/sub/file.txt" and then Revision_ID = Version);
         case Action is
            when Accounts.Sync_File =>
               pragma Assert (Require_Missing = (Length (Version) = 0));
               pragma Assert (Source = Accounts.Inspect_Archive (Local));
               Sent := Sent + 1;
               Remote_Data := To_Unbounded_String (Files.Read_Raw_File (Local));
               Version := To_Unbounded_String (if Sent = 1 then "one" else "two");
            when Accounts.Read_Only =>
               Received := Received + 1;
               Files.Write_Raw_File (Local, To_String (Remote_Data));
            when Accounts.Verify_File =>
               return (if Files.Read_Raw_File (Local) = Remote_Data then Proton_Drive.SDK_Ok
                       else Proton_Drive.SDK_Content_Mismatch);
            when others => raise Program_Error;
         end case;
         Report.Revision_ID := Version;
         return Proton_Drive.SDK_Ok;
      end Drive;
      function Run (Preview : Boolean := False) return Boolean is
        (Trees.Run (Session, "tree", Root, State, True, Preview, Totals, Diagnostic, Drive'Access));
   begin
      pragma Assert (Base /= "");
      Ada.Directories.Create_Directory (Root);
      Ada.Directories.Create_Directory (Root & "/sub");
      Ada.Directories.Create_Directory (State);
      pragma Assert (Backup.Platform.Set_Permissions (State, 8#700#));
      Files.Write_Raw_File (Session, "fixture");
      if Hostkit.Fs.Create_Hard_Link (Session, Root & "/secret") then
         pragma Assert (not Run and then Sent = 0);
         Ada.Directories.Delete_File (Root & "/secret");
      end if;
      Files.Write_Raw_File (Local_File, "original");
      pragma Assert (Run (True) and then Sent = 0 and then Totals.Uploaded = 1, To_String (Diagnostic));
      pragma Assert (Run and then Sent = 1 and then Remote_Data = "original", To_String (Diagnostic));
      pragma Assert (Run and then Totals.Unchanged = 1 and then Sent = 1);
      Files.Write_Raw_File (Local_File, "local edit");
      pragma Assert (Run and then Sent = 2 and then Remote_Data = "local edit");
      Version := To_Unbounded_String ("three");
      Remote_Data := To_Unbounded_String ("remote edit");
      pragma Assert (Run and then Received = 1 and then Files.Read_Raw_File (Local_File) = Remote_Data);
      Version := To_Unbounded_String ("four");
      Remote_Data := To_Unbounded_String ("another edit");
      Files.Write_Raw_File (Local_File, "conflict");
      pragma Assert (not Run and then Totals.Conflicts = 1 and then Sent = 2 and then Received = 1);
      pragma Assert (Files.Read_Raw_File (Local_File) = "conflict" and then Remote_Data = "another edit");
      Unsafe := True;
      pragma Assert (not Run and then not Ada.Directories.Exists (Base & "/escape"));
      Files.Delete_Tree (Base);
   end Check_Trees;

   procedure Check_Retries is
      use Http_Client;
      use type Errors.Result_Status;
      procedure Check
        (Operation : Accounts.Endpoint; HTTP : Natural; Expected : Positive;
         After : String := ""; Duplicate : Boolean := False; Succeed : Boolean := False;
         Minimum : Natural := 0)
      is
         Count, Waits : Natural := 0;
         function Attempt (Code : out Natural; Fields : out Headers.Header_List) return Proton_Drive.SDK_Status is
         begin
            Count := Count + 1;
            Fields := Headers.Empty;
            if Succeed and then Count = Expected then
               Code := 200;
               return Proton_Drive.SDK_Ok;
            end if;
            Code := HTTP;
            if After /= "" then
               pragma Assert (Headers.Add (Fields, "Retry-After", After) = Errors.Ok);
               if Duplicate then
                  pragma Assert (Headers.Add (Fields, "retry-after", "5") = Errors.Ok);
               end if;
            end if;
            return (if Code = 429 then Proton_Drive.SDK_Rate_Limited else Proton_Drive.SDK_HTTP_Failed);
         end Attempt;
         procedure Wait (Seconds : Duration) is
         begin
            Waits := Waits + 1;
            pragma Assert (Waits = Count and then Seconds = Duration (Natural'Max (Minimum, Count)));
         end Wait;
         Result : constant Proton_Drive.SDK_Status :=
           Accounts.Execute_With_Retry (Operation, Attempt'Access, Wait'Access);
      begin
         pragma Assert (Count = Expected and then Waits = Expected - 1);
         pragma Assert (Result = (if Succeed then Proton_Drive.SDK_Ok
                                  elsif HTTP = 429 then Proton_Drive.SDK_Rate_Limited
                                  else Proton_Drive.SDK_HTTP_Failed));
      end Check;
   begin
      for Op in Accounts.Endpoint loop
         if Op in Accounts.My_Files | Accounts.User_Keys | Accounts.Key_Salts | Accounts.Address_Keys
           | Accounts.Children | Accounts.Links | Accounts.Revision | Accounts.Storage | Accounts.Verification
         then
            Check (Op, 429, 3);
            Check (Op, 503, 2, "10", Succeed => True, Minimum => 10);
         else
            Check (Op, 429, 1, "1");
            Check (Op, 503, 1);
         end if;
      end loop;
      Check (Accounts.Storage, 502, 3, Succeed => True);
      Check (Accounts.Links, 504, 3, "0");
      Check (Accounts.Revision, 429, 3, "3", Minimum => 3);
      Check (Accounts.Revision, 429, 1, "11");
      Check (Accounts.Children, 503, 1, "99999999999999999999");
      Check (Accounts.Storage, 429, 1, "invalid");
      Check (Accounts.Links, 503, 1, "1", Duplicate => True);
      Check (Accounts.Revision, 401, 1);
      Check (Accounts.Storage, 403, 1);
      Check (Accounts.Storage, 0, 1);
   end Check_Retries;

   function Generate (Message : String) return Boolean is
     (SRP.Generate (4, "abc123", "yKlc5/CvObfoiw==", Message, Server, Random, Proofs));
begin
   Check_Retries;
   Ada.Environment_Variables.Clear ("BACKUP_PROTON_PARALLEL_READS");
   Check_Trees;
   pragma Assert (Accounts.Upload_Block_Size (0) = 0);
   pragma Assert (Accounts.Upload_Block_Size (1) = 262_144);
   pragma Assert (Accounts.Upload_Block_Size (4_294_967_296) = 262_144);
   pragma Assert (Accounts.Upload_Block_Size (4_294_967_297) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (68_719_476_736) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (68_719_476_737) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (274_877_906_944) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (274_877_906_945) = 0);
   CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
   pragma Assert (Generate (Modulus));
   pragma Assert (SRP.Client_Proof (Proofs) = Client_Proof);
   pragma Assert (SRP.Accept_Server (Proofs, Server_Proof));
   pragma Assert (not SRP.Accept_Server (Proofs, Client_Proof));
   Bad (78) := (if Bad (78) = 'A' then 'B' else 'A');
   pragma Assert (not Generate (Bad));
   pragma Assert (not SRP.Accept_Server (Proofs, Server_Proof));
   pragma Assert (not Generate (Modulus & "trailing bytes"));
   --  Exercise a complete offline Core exchange and a rotated vault.
   CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
   pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic) = Proton_Drive.SDK_Ok);
   pragma Assert (Mock.Bootstrap (Item, Diagnostic) = Proton_Drive.SDK_Ok and then Calls = 6);
   declare
      Dir : constant String := Hostkit.Fs.Create_Temporary_Directory ("backup-proton-account-");
      Path : constant String := Dir & "/account";
   begin
      pragma Assert (Dir /= "");
      pragma Assert (Accounts.Save (Path, "test-only", Item, Diagnostic));
      pragma Assert (Accounts.Refreshed (Item) and then Length (Diagnostic) = 0);
      pragma Assert (not Accounts.Save (Path, "different", Item, Diagnostic));
      pragma Assert (Length (Diagnostic) > 0);
      pragma Assert (not Accounts.Load (Path, "different", Item, Diagnostic));
      pragma Assert (Accounts.Load (Path, "test-only", Item, Diagnostic));
      pragma Assert (not Accounts.Refreshed (Item));
      pragma Assert (Accounts.Save (Path, "test-only", Item, Diagnostic, Replacing => True));
      pragma Assert (Mock.Bootstrap (Item, Diagnostic) = Proton_Drive.SDK_Ok and then Calls = 7);
      declare
         Space : Accounts.Quota_Info;
         Before : constant Natural := Calls;
      begin
         Plan := Shared;
         pragma Assert (Mock.Check_Quota (Item, Space, Diagnostic) = Proton_Drive.SDK_Ok);
         pragma Assert (Calls = Before + 1 and then not Space.Split
                        and then Accounts.Available (Space) = 6_442_450_944);
         Plan := Split;
         pragma Assert (Mock.Check_Quota (Item, Space, Diagnostic) = Proton_Drive.SDK_Ok);
         pragma Assert (Space.Split and then Space.Used = 25 and then Space.Limit = 100);
         pragma Assert (Accounts.Fits (Space, 75) and then not Accounts.Fits (Space, 76));
         Plan := Over_Limit;
         pragma Assert (Mock.Check_Quota (Item, Space, Diagnostic) = Proton_Drive.SDK_Ok);
         pragma Assert (Accounts.Available (Space) = 0 and then not Accounts.Fits (Space, 1));
         for Invalid in Incomplete .. Wrong_User loop
            Plan := Invalid;
            pragma Assert (Mock.Check_Quota (Item, Space, Diagnostic) = Proton_Drive.SDK_HTTP_Failed);
            pragma Assert (Length (Diagnostic) > 0 and then Space.Limit = 0);
         end loop;
         Plan := Unreported;
         pragma Assert (Mock.Check_Quota (Item, Space, Diagnostic) = Proton_Drive.SDK_HTTP_Failed);
      end;
      pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Visit'Access) = Proton_Drive.SDK_Ok);
      pragma Assert (Listed = 1);
      Corrupt := True;
      pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Visit'Access)
                     = Proton_Drive.SDK_Crypto_Unavailable);
      pragma Assert (Listed = 1);
      pragma Assert (Mock.Bootstrap (Item, Diagnostic, "wrong") = Proton_Drive.SDK_Crypto_Unavailable);
      Corrupt := False;
      declare
         Name : constant String := "offline-folder-hash-key";
         Paths : Unbounded_String;
         procedure Collect (Path : String; Folder : Boolean) is
         begin
            Append (Paths, Path & (if Folder then "/" else "") & ASCII.LF);
         end Collect;
         procedure Observe (Path, Version : String) is
         begin
            Append (Paths, Path & "=" & Version);
         end Observe;
         function List (Folder : String := ""; Recursive : Boolean := False) return Proton_Drive.SDK_Status is
         begin
            Paths := Null_Unbounded_String;
            return Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect'Access,
                                   Remote_Path => Folder, Recursive => Recursive);
         end List;
      begin
         Mode := Good;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect'Access,
                                        Remote_Path => Name, Recursive => True, Observe => Observe'Access)
                        = Proton_Drive.SDK_Ok and then Paths = Name & "=r");
         pragma Assert (List (Name) = Proton_Drive.SDK_Ok and then Paths = Name & ASCII.LF);
         pragma Assert (List (Recursive => True) = Proton_Drive.SDK_Ok);
         pragma Assert (Paths = Name & "/" & ASCII.LF & Name & "/" & Name & ASCII.LF);
         pragma Assert (List (Name, True) = Proton_Drive.SDK_Ok and then Paths = Name & ASCII.LF);
         pragma Assert (List ("missing") = Proton_Drive.SDK_Not_Found and then Length (Paths) = 0);
         pragma Assert (List (Name & "/" & Name) = Proton_Drive.SDK_Invalid_Config and then Length (Paths) = 0);
         Fail_Nested_Page := True;
         pragma Assert (List (Recursive => True) = Proton_Drive.SDK_Rate_Limited);
         Fail_Nested_Page := False;
         Folder_Cycle := True;
         pragma Assert (List (Recursive => True) /= Proton_Drive.SDK_Ok and then Cycle_Requests = 1);
         pragma Assert (Length (Paths) = 0);
         Folder_Cycle := False;
         pragma Assert (Storage_Calls = 0 and then Drafts = 0 and then Revisions = 0);
      end;
      declare
         use type Accounts.Transfer_Outcome;
         Report : aliased Accounts.Transfer_Report;
         procedure Check_Report (Outcome : Accounts.Transfer_Outcome; ID : String := ""; Resumed : Boolean := False) is
         begin
            pragma Assert (Report.Outcome = Outcome and then Report.Revision_ID = ID
                           and then Report.From_Checkpoint = Resumed);
         end Check_Report;
         Output : constant String := Dir & "/restored";
         Pin : constant String := Output & ".proton-restore";
         Cached : constant String := Output & ".proton-block-"
           & "43084f7a9821a607aaaa916845fde6dffc60cedfbc052aa55773803cd02361e6";
         Expected : constant String := "PK" & Ch (3) & Ch (4) & Ch (0) & Ch (255) & "backup test";
         function Remote_Name return String is
           (if Mode = Good then "offline-folder-hash-key/offline-folder-hash-key" else "offline-folder-hash-key");
         function Download return Proton_Drive.SDK_Status is
           (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                            Destination => Output, Resume => True, Report => Report'Access));
         function Pinned (Inspect : Boolean := False; Override_ID : String := "") return Proton_Drive.SDK_Status is
           (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                            Destination => Output, Revision_ID => Override_ID, Report => Report'Access,
                            Action => (if Inspect then Accounts.Inspect_Restore else Accounts.Resume_Pinned)));
         function Pinned_Upload (Name : String := "nightly.zip"; Inspect : Boolean := True)
                                 return Proton_Drive.SDK_Status is
           (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                            Destination => Output, Report => Report'Access,
                            Action => (if Inspect then Accounts.Inspect_Upload else Accounts.Recover_Upload)));
         function Verify (Resume : Boolean := False) return Proton_Drive.SDK_Status is
           (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                            Destination => Output, Resume => Resume, Action => Accounts.Verify_File,
                            Report => Report'Access));
         procedure Check_Mismatch (Local : String) is
         begin
            Project_Tools.Files.Write_Raw_File (Output, Local);
            pragma Assert (Verify = Proton_Drive.SDK_Content_Mismatch, To_String (Diagnostic));
            Check_Report (Accounts.No_Transfer);
            pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Local);
         end Check_Mismatch;
      begin
         declare
            Count : Natural := 0;
            procedure Collect (Info : Accounts.Revision_Info) is
            begin
               Count := Count + 1;
               if Count = 1 then
                  pragma Assert (Info.ID = "r" and then Info.Active and then Info.Size = 4_294_967_297);
                  pragma Assert (Info.Created = 1_700_000_000);
               else
                  pragma Assert (Info.ID = "old" and then not Info.Active and then Info.Created = -1);
               end if;
            end Collect;
            function Versions return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                               On_Revision => Collect'Access));
            function Read_Old (ID : String := "old"; Compare : Boolean := False) return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                               Destination => Output, Revision_ID => ID,
                               Action => (if Compare then Accounts.Verify_File else Accounts.Read_Only),
                               Report => Report'Access));
         begin
            Mode := Good;
            History := Previous;
            declare
               use type Hostkit.Locks.Lock_Outcome;
               Guard : Hostkit.Locks.Lock;
            begin
               pragma Assert (Hostkit.Locks.Acquire (Output & ".proton-part.lock", Hostkit.Locks.Lock_Exclusive,
                                                     False, Guard) = Hostkit.Locks.Lock_Ok);
               pragma Assert (Read_Old = Proton_Drive.SDK_Invalid_Config and then Storage_Calls = 0);
               Hostkit.Locks.Release (Guard);
            end;
            pragma Assert (Versions = Proton_Drive.SDK_Ok and then Count = 2);
            History := Duplicate;
            pragma Assert (Versions = Proton_Drive.SDK_HTTP_Failed and then Count = 2);
            pragma Assert (Read_Old ("../r") = Proton_Drive.SDK_Invalid_Config);
            for Failure in Draft_Only .. Other_Signer loop
               History := Failure;
               pragma Assert (Read_Old = Proton_Drive.SDK_Crypto_Unavailable);
               pragma Assert (not Ada.Directories.Exists (Output) and then Storage_Calls = 0);
            end loop;
            History := Previous;
            pragma Assert (Read_Old = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Downloaded, "old");
            pragma Assert (Storage_Calls = 3 and then Project_Tools.Files.Read_Raw_File (Output) = Expected);
            pragma Assert (Read_Old (Compare => True) = Proton_Drive.SDK_Ok);
            Check_Report (Accounts.Content_Matched, "old");
            pragma Assert (Read_Old = Proton_Drive.SDK_Invalid_Config);
            Ada.Directories.Delete_File (Output);
            History := Current;
         end;
         pragma Assert (Pinned = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Pinned (Inspect => True) = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (not Ada.Directories.Exists (Pin) and then not Ada.Directories.Exists (Output));
         for Failure in Bad_Manifest .. Bad_URL loop
            Mode := Failure;
            Storage_Calls := 0;
            pragma Assert (Download = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Storage_Calls = (case Mode is
                              when Bad_Block => 2, when Bad_Renewal => 1, when others => 0));
            if Mode in Bad_Block | Bad_Renewal then
               pragma Assert (Project_Tools.Files.Read_Raw_File (Cached) = Cipher_0);
            end if;
            pragma Assert (not Ada.Directories.Exists (Output) and then
                           not Ada.Directories.Exists (Output & ".proton-part"));
         end loop;
         Mode := Good;
         declare
            Original : constant String := Project_Tools.Files.Read_Raw_File (Pin);
            Before : constant Natural := Revisions;
         begin
            pragma Assert (Ada.Strings.Fixed.Index (Original, "BEGIN PGP MESSAGE") > 0);
            pragma Assert (Ada.Strings.Fixed.Index (Original, "RestoreRevision") = 0);
            --  There is no plaintext part left. A fresh restore must still
            --  respect the checkpoint before requesting a new manifest.
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                           Destination => Output) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Revisions = Before and then Storage_Calls = 0);
            pragma Assert (Project_Tools.Files.Read_Raw_File (Pin) = Original);
            pragma Assert (not Ada.Directories.Exists (Output));
            Project_Tools.Files.Write_Raw_File (Pin, "unrelated");
            pragma Assert (Pinned = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Download = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Project_Tools.Files.Read_Raw_File (Pin) = "unrelated");
            Project_Tools.Files.Write_Raw_File (Pin, Original);
            Stale := True;
            pragma Assert (Download = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Ada.Strings.Fixed.Index (To_String (Diagnostic), "--revision r") > 0);
            pragma Assert (Revisions = Before and then Storage_Calls = 0);
            pragma Assert (not Ada.Directories.Exists (Output) and then Ada.Directories.Exists (Cached));
            pragma Assert (Project_Tools.Files.Read_Raw_File (Pin) = Original);
            History := Former;
            pragma Assert (Pinned (Override_ID => "r") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Pinned (Inspect => True) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Restore_Inspected, "r", Resumed => True);
            pragma Assert (Report.Reused_Blocks = 1 and then Report.Missing_Blocks = 1);
            pragma Assert (Report.Downloaded_Blocks = 0 and then Storage_Calls = 0);
            pragma Assert (not Ada.Directories.Exists (Output)
                           and then not Ada.Directories.Exists (Output & ".proton-part"));
            pragma Assert (Project_Tools.Files.Read_Raw_File (Pin) = Original);
            pragma Assert (Project_Tools.Files.Read_Raw_File (Cached) = Cipher_0);
            Project_Tools.Files.Write_Raw_File (Cached, "invalid cache");
            pragma Assert (Pinned (Inspect => True) = Proton_Drive.SDK_Ok);
            pragma Assert (Report.Reused_Blocks = 0 and then Report.Missing_Blocks = 2 and then Storage_Calls = 0);
            pragma Assert (Project_Tools.Files.Read_Raw_File (Cached) = "invalid cache");
            Project_Tools.Files.Write_Raw_File (Cached, Cipher_0);
            History := Current;
            pragma Assert (Pinned = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Storage_Calls = 0 and then not Ada.Directories.Exists (Output));
            History := Former;
            Replace_Pin := To_Unbounded_String (Pin);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                           Destination => Output, Revision_ID => "r", Resume => True)
                           = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (not Ada.Directories.Exists (Output));
            pragma Assert (Project_Tools.Files.Read_Raw_File (Pin) = "replacement");
            Project_Tools.Files.Write_Raw_File (Pin, Original);
            Storage_Calls := 0;
            pragma Assert (Pinned (Inspect => True) = Proton_Drive.SDK_Ok);
            pragma Assert (Report.Reused_Blocks = 2 and then Report.Missing_Blocks = 0);
            pragma Assert (Pinned = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Downloaded, "r", Resumed => True);
            pragma Assert (Storage_Calls = 0 and then Report.Reused_Blocks = 2);
            pragma Assert (not Report.Checkpoint_Retained and then not Ada.Directories.Exists (Pin));
            pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
            Ada.Directories.Delete_File (Output);
            Stale := False;
            History := Current;
            Mode := Bad_Block;
            pragma Assert (Download = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Ada.Directories.Exists (Pin) and then Ada.Directories.Exists (Cached));
            Storage_Calls := 0;
            Mode := Good;
         end;
         declare
            use type Hostkit.Locks.Lock_Outcome;
            Guard : Hostkit.Locks.Lock;
            Part : constant String := Output & ".proton-part";
         begin
            Project_Tools.Files.Write_Raw_File (Part, "previous attempt");
            Project_Tools.Files.Write_Raw_File (Part & ".1", "unrelated");
            pragma Assert (Hostkit.Locks.Acquire (Part & ".lock", Hostkit.Locks.Lock_Exclusive, False, Guard)
                           = Hostkit.Locks.Lock_Ok);
            pragma Assert (Download = Proton_Drive.SDK_Invalid_Config and then Storage_Calls = 0);
            Hostkit.Locks.Release (Guard);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                           Destination => Output) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Storage_Calls = 0 and then not Ada.Directories.Exists (Output));
            Mode := Bad_Block;
            pragma Assert (Download = Proton_Drive.SDK_Crypto_Unavailable and then Storage_Calls = 1);
            pragma Assert (not Ada.Directories.Exists (Part & ".2") and then not Ada.Directories.Exists (Output));
            Check_Report (Accounts.No_Transfer);
            Mode := Good;
            Storage_Calls := 0;
            pragma Assert (Download = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Downloaded, "r", Resumed => True);
            pragma Assert (Report.Preserved_Part and then Report.Reused_Blocks = 1
                           and then Report.Downloaded_Blocks = 1);
            pragma Assert (Project_Tools.Files.Read_Raw_File (Part) = "previous attempt");
            pragma Assert (Project_Tools.Files.Read_Raw_File (Part & ".1") = "unrelated");
            pragma Assert (not Ada.Directories.Exists (Part & ".2"));
            Ada.Directories.Delete_File (Part);
            Ada.Directories.Delete_File (Part & ".1");
         end;
         pragma Assert (Storage_Calls = 2 and then not Ada.Directories.Exists (Cached));
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
         pragma Assert (Download = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
         Ada.Directories.Delete_File (Output);
         --  A replacement part must neither be published nor deleted.
         if GNAT.OS_Lib.Directory_Separator = '/' then
            declare
               Part : constant String := Output & ".proton-part";
            begin
               Replace_Part := To_Unbounded_String (Part);
               pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                              Destination => Output) = Proton_Drive.SDK_Invalid_Config);
               pragma Assert (not Ada.Directories.Exists (Output));
               pragma Assert (Project_Tools.Files.Read_Raw_File (Part) = [1 .. Expected'Length => 'X']);
               pragma Assert (Project_Tools.Files.Read_Raw_File (Part & ".moved") = Expected);
               Ada.Directories.Delete_File (Part);
               Ada.Directories.Delete_File (Part & ".moved");
            end;
         end if;
         --  Change a reused cache file while the second block is in flight.
         Project_Tools.Files.Write_Raw_File (Cached, Cipher_0);
         Replace_Pin := To_Unbounded_String (Cached);
         Storage_Calls := 0;
         pragma Assert (Download = Proton_Drive.SDK_Ok, To_String (Diagnostic));
         Check_Report (Accounts.Downloaded, "r");
         pragma Assert (Report.Retained_Cache_Files = 1 and then Report.Reused_Blocks = 1);
         pragma Assert (Project_Tools.Files.Read_Raw_File (Cached) = "replacement");
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
         Ada.Directories.Delete_File (Output);
         Project_Tools.Files.Write_Raw_File (Cached, "invalid cache");
         Storage_Calls := 0;
         pragma Assert (Download = Proton_Drive.SDK_Ok and then Storage_Calls = 3);
         pragma Assert (not Report.From_Checkpoint and then Report.Retained_Cache_Files = 0);
         pragma Assert (not Report.Preserved_Part and then Report.Reused_Blocks = 0
                        and then Report.Downloaded_Blocks = 2);
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
         pragma Assert (Project_Tools.Files.Read_Raw_File (Cached) = "invalid cache");
         --  Comparison must neither publish a local file nor trust a cache.
         Project_Tools.Files.Write_Raw_File (Output & ".proton-part", "keep");
         Storage_Calls := 0;
         declare
            package Env renames Ada.Environment_Variables;
            Key : constant String := Dir & "/session-key";
            Mailbox : constant String := Dir & "/mailbox";
            Before : constant Natural := Calls;
            function Stored return Proton_Drive.SDK_Status is
              (Mock.Stored_Transfer (Path, Remote_Name, Output, Accounts.Verify_File, Diagnostic,
                                     Report => Report'Access));
         begin
            Env.Set ("BACKUP_PROTON_SESSION_KEY_FILE", Key);
            Env.Set ("BACKUP_PROTON_MAILBOX_PASSWORD_FILE", Mailbox);
            pragma Assert (Stored = Proton_Drive.SDK_Provider_Missing);
            Project_Tools.Files.Write_Raw_File (Key, "test-only" & ASCII.LF);
            Project_Tools.Files.Write_Raw_File (Mailbox, "fixture-password" & ASCII.LF & "extra");
            pragma Assert (Backup.Platform.Set_Permissions (Key, 8#600#));
            pragma Assert (Backup.Platform.Set_Permissions (Mailbox, 8#600#));
            pragma Assert (Stored = Proton_Drive.SDK_Provider_Missing);
            Project_Tools.Files.Write_Raw_File (Mailbox, "fixture-password" & ASCII.CR & ASCII.LF);
            if GNAT.OS_Lib.Directory_Separator = '/' then
               pragma Assert (Backup.Platform.Set_Permissions (Mailbox, 8#644#));
               pragma Assert (Stored = Proton_Drive.SDK_Provider_Missing);
            end if;
            pragma Assert (Calls = Before);
            pragma Assert (Backup.Platform.Set_Permissions (Mailbox, 8#600#));
            Parallel_Test := True;
            Env.Set ("BACKUP_PROTON_PARALLEL_READS", "2");
            pragma Assert (Stored = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Content_Matched, "r");
            Mode := Bad_Block;
            pragma Assert (Verify = Proton_Drive.SDK_Crypto_Unavailable);
            Mode := Good;
            Env.Clear ("BACKUP_PROTON_PARALLEL_READS");
            Parallel_Test := False;
            Env.Clear ("BACKUP_PROTON_SESSION_KEY_FILE");
            Env.Clear ("BACKUP_PROTON_MAILBOX_PASSWORD_FILE");
            Storage_Calls := 0;
         end;
         pragma Assert (Verify = Proton_Drive.SDK_Ok and then Storage_Calls = 3, To_String (Diagnostic));
         pragma Assert (Verify (Resume => True) /= Proton_Drive.SDK_Ok and then Storage_Calls = 3);
         Mode := Bad_Block;
         pragma Assert (Verify = Proton_Drive.SDK_Crypto_Unavailable);
         Mode := Bad_Manifest;
         pragma Assert (Verify = Proton_Drive.SDK_Crypto_Unavailable);
         Mode := Good;
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
         Check_Mismatch ("X" & Expected (2 .. Expected'Last));
         Check_Mismatch (Expected (1 .. Expected'Last - 1));
         Check_Mismatch (Expected & "X");
         pragma Assert (Project_Tools.Files.Read_Raw_File (Cached) = "invalid cache");
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output & ".proton-part") = "keep");
         Ada.Directories.Delete_File (Output & ".proton-part");
         Ada.Directories.Delete_File (Output);
         pragma Assert (Verify = Proton_Drive.SDK_Invalid_Config and then not Ada.Directories.Exists (Output));
         Project_Tools.Files.Write_Raw_File (Output, [1 .. 262_145 => 'Z']);
         Mode := Writing;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "backups",
                                        Action => Accounts.Make_Folder) = Proton_Drive.SDK_Ok);
         declare
            function Ensure (Path : String) return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Path,
                               Action => Accounts.Make_Path));
            Target : constant String := "nightly backups/2026";
            Before : constant Natural := Calls;
         begin
            pragma Assert (Ensure ("missing/../leaf") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Ensure ("missing//leaf") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Ensure ("missing/bad:name") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Ensure (To_String (64 * "a/") & "b") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Calls = Before);
            pragma Assert (Ensure ("offline-folder-hash-key/leaf") = Proton_Drive.SDK_Invalid_Config);
            Building_Path := True;
            Wrong_Parent := True;
            pragma Assert (Ensure (Target) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Created_Folders = 1);
            Wrong_Parent := False;
            pragma Assert (Ensure (Target) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            pragma Assert (Created_Folders = 2);
            pragma Assert (Ensure (Target) = Proton_Drive.SDK_Ok and then Created_Folders = 2);
         end;
         declare
            use type Hostkit.Locks.Lock_Outcome;
            Guard : Hostkit.Locks.Lock;
            State : constant String := Output & ".proton-upload";
            Target : constant String := "nightly backups/2026/nightly.zip";
            function Send (Local : String := Output; Name : String := Target;
                           Action : Accounts.Drive_Action := Accounts.Upload_With_Parents;
                           Missing : Boolean := False; Resume : Boolean := True)
                           return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                               Destination => Local, Resume => Resume, Action => Action, Require_Missing => Missing));
            Before : constant Natural := Calls;
         begin
            Created_Folders := 0;
            pragma Assert (Send (Name => "missing/../nightly.zip") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Send (Dir & "/missing.zip") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Send (Dir) = Proton_Drive.SDK_Invalid_Config);
            Project_Tools.Files.Write_Raw_File (Dir & "/empty.zip", "");
            pragma Assert (Send (Dir & "/empty.zip") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Calls = Before);
            pragma Assert (Send (Action => Accounts.Upload) = Proton_Drive.SDK_Not_Found);
            pragma Assert (Hostkit.Locks.Acquire (State & ".lock", Hostkit.Locks.Lock_Exclusive, False, Guard)
                           = Hostkit.Locks.Lock_Ok);
            pragma Assert (Send = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Send (Resume => False) = Proton_Drive.SDK_Invalid_Config);
            Hostkit.Locks.Release (Guard);
            pragma Assert (Created_Folders = 0 and then Drafts = 0);
            Plan := Split;
            pragma Assert (Send = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Created_Folders = 0 and then Drafts = 0);
            Plan := Shared;
            Mode := Lost_Commit_ACK;
            --  A fresh upload has no prefix. Simulate a lost commit reply.
            pragma Assert (Send = Proton_Drive.SDK_HTTP_Failed, To_String (Diagnostic));
            pragma Assert (Created_Folders = 2 and then Drafts = 1 and then Commits = 1 and then Sends = 2);
            pragma Assert (Ada.Directories.Exists (State));
            Created_Folders := 0;
            pragma Assert (Send (Resume => False) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Send = Proton_Drive.SDK_Not_Found);
            pragma Assert (Created_Folders = 0 and then Drafts = 1 and then Ada.Directories.Exists (State));
            Created_Folders := 2;
            Plan := Over_Limit;
            Mode := Already_Committed;
            pragma Assert (Send = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            pragma Assert (Created_Folders = 2 and then Drafts = 1 and then Commits = 1 and then Sends = 2);
            pragma Assert (Reads = 2 and then not Ada.Directories.Exists (State));
            Created_Folders := 0;
            pragma Assert (Send (Action => Accounts.Sync_With_Parents) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Created_Folders = 0);
            Plan := Unreported;
            Mode := Writing;
            pragma Assert (Send (Action => Accounts.Sync_With_Parents, Missing => True)
                           = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            pragma Assert (Created_Folders = 2 and then Drafts = 2 and then Commits = 2);
            Building_Path := False;
            Commits := 0;
         end;
         for Test in Writing .. Bad_Readback loop
            Mode := Test;
            Renewal := (if Test = Writing then Renew_Read else No_Renewal);
            declare
               Result : constant Proton_Drive.SDK_Status :=
                 Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "nightly.zip",
                                 Destination => Output, Action => Accounts.Upload, Report => Report'Access);
            begin
               pragma Assert ((Result = Proton_Drive.SDK_Ok) = (Mode = Writing), To_String (Diagnostic));
               if Mode = Writing then
                  Check_Report (Accounts.File_Created, "rev");
               else
                  Check_Report (Accounts.No_Transfer);
               end if;
               case Test is
                  when Writing =>
                     pragma Assert (Commits = 1 and then Reads = 2 and then Renewals = 1 and then Renewed_Reads = 1);
                  when Mismatch => pragma Assert (Commits = 1 and then Uploaded_Count = 0);
                  when Bad_Readback => pragma Assert (Commits = 2 and then Reads = 1);
               end case;
            end;
         end loop;
         declare
            State : constant String := Output & ".proton-upload";
            function Retry (Name : String := "nightly.zip") return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                               Destination => Output, Resume => True, Action => Accounts.Upload));
         begin
            Drafts := 0;
            Commits := 0;
            Sends := 0;
            Revisions := 0;
            Mode := Lost_Block_ACK;
            pragma Assert (Pinned_Upload = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Pinned_Upload (Inspect => False) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Drafts = 0 and then Sends = 0 and then Commits = 0);
            declare
               use type Hostkit.Locks.Lock_Outcome;
               Guard : Hostkit.Locks.Lock;
            begin
               pragma Assert (Hostkit.Locks.Acquire (State & ".lock", Hostkit.Locks.Lock_Exclusive, False, Guard)
                              = Hostkit.Locks.Lock_Ok);
               pragma Assert (Retry /= Proton_Drive.SDK_Ok and then Drafts = 0);
               Hostkit.Locks.Release (Guard);
            end;
            pragma Assert (Retry = Proton_Drive.SDK_HTTP_Failed, To_String (Diagnostic));
            pragma Assert (Drafts = 1 and then Sends = 1 and then Commits = 0);
            declare
               Original : constant String := Project_Tools.Files.Read_Raw_File (State);
               Changed : String := Original;
            begin
               pragma Assert (Ada.Strings.Fixed.Index (Original, "BEGIN PGP MESSAGE") /= 0);
               pragma Assert (Ada.Strings.Fixed.Index (Original, To_String (Sent_Packet)) = 0);
               pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "nightly.zip",
                                              Destination => Output, Action => Accounts.Upload)
                              = Proton_Drive.SDK_Invalid_Config);
               pragma Assert (Project_Tools.Files.Read_Raw_File (State) = Original);
               pragma Assert (Retry ("other.zip") /= Proton_Drive.SDK_Ok);
               pragma Assert (Pinned_Upload ("other.zip") /= Proton_Drive.SDK_Ok);
               Project_Tools.Files.Write_Raw_File (Output, [1 .. 262_145 => 'Y']);
               pragma Assert (Pinned_Upload /= Proton_Drive.SDK_Ok);
               pragma Assert (Retry /= Proton_Drive.SDK_Ok);
               Project_Tools.Files.Write_Raw_File (Output, [1 .. 262_145 => 'Z']);
               Changed (200) := (if Changed (200) = 'A' then 'B' else 'A');
               Project_Tools.Files.Write_Raw_File (State, Changed);
               pragma Assert (Retry /= Proton_Drive.SDK_Ok);
               pragma Assert (Project_Tools.Files.Read_Raw_File (State) = Changed);
               Project_Tools.Files.Write_Raw_File (State, Original);
               pragma Assert (Drafts = 1 and then Sends = 1 and then Revisions = 0);
            end;
            Mode := Bad_Prefix;
            pragma Assert (Retry /= Proton_Drive.SDK_Ok);
            pragma Assert (Sends = 1 and then Commits = 0 and then Revisions = 1);
            pragma Assert (Pinned_Upload /= Proton_Drive.SDK_Ok);
            Mode := Lost_Commit_ACK;
            declare
               Original : constant String := Project_Tools.Files.Read_Raw_File (State);
            begin
               Replace_Pin := To_Unbounded_String (State);
               pragma Assert (Pinned_Upload /= Proton_Drive.SDK_Ok);
               Check_Report (Accounts.No_Transfer);
               pragma Assert (Project_Tools.Files.Read_Raw_File (State) = "replacement");
               Project_Tools.Files.Write_Raw_File (State, Original);
               for Fault in Renew_Read .. Reject_Again loop
                  Renewal := Fault;
                  Renewals := 0;
                  Renewed_Reads := 0;
                  pragma Assert ((Pinned_Upload = Proton_Drive.SDK_Ok) = (Fault = Renew_Read), Fault'Image);
                  pragma Assert (Renewals = 1 and then
                    Renewed_Reads = (if Fault in Renew_Read | Reject_Again then 1 else 0));
                  pragma Assert (Project_Tools.Files.Read_Raw_File (State) = Original);
                  pragma Assert (Drafts = 1 and then Sends = 1 and then Commits = 0);
               end loop;
               Renewal := No_Renewal;
               pragma Assert (Pinned_Upload = Proton_Drive.SDK_Ok, To_String (Diagnostic));
               Check_Report (Accounts.Draft_Inspected, "rev", Resumed => True);
               pragma Assert (Report.Reused_Blocks = 1 and then Report.Missing_Blocks = 1);
               pragma Assert (Project_Tools.Files.Read_Raw_File (State) = Original);
               pragma Assert (Drafts = 1 and then Sends = 1 and then Commits = 0);
            end;
            pragma Assert (Retry = Proton_Drive.SDK_HTTP_Failed, To_String (Diagnostic));
            pragma Assert (Drafts = 1 and then Sends = 2 and then Commits = 1);
            pragma Assert (Ada.Directories.Exists (State));
            Mode := Already_Committed;
            pragma Assert (Pinned_Upload = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Commit_Inspected, "rev", Resumed => True);
            pragma Assert (Report.Reused_Blocks = 2 and then Report.Missing_Blocks = 0);
            pragma Assert (Ada.Directories.Exists (State) and then Commits = 1);
            pragma Assert (Retry = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            pragma Assert (Drafts = 1 and then Sends = 2 and then Commits = 1 and then Reads = 2);
            pragma Assert (not Ada.Directories.Exists (State));
         end;
         declare
            Name : constant String := "offline-folder-hash-key";
            function Update (Path : String := Name; Base : String := ""; Resume : Boolean := True)
                             return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Path, Revision_ID => Base,
                               Destination => Output, Resume => Resume, Action => Accounts.New_Revision,
                               Report => Report'Access));
         begin
            Revising := True;
            Sends := 0;
            Commits := 0;
            Drafts := 0;
            Mode := Listing;
            pragma Assert (Update /= Proton_Drive.SDK_Ok);
            Mode := Writing;
            pragma Assert (Update ("missing.zip", "r") = Proton_Drive.SDK_Not_Found);
            pragma Assert (Update (Base => "bad/id") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Update (Base => "old") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Update (Base => "old", Resume => False) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (not Ada.Directories.Exists (Output & ".proton-upload"));
            pragma Assert (Revision_Drafts = 0 and then Drafts = 0);
            Conflict := True;
            pragma Assert (Update = Proton_Drive.SDK_HTTP_Failed);
            pragma Assert (Revision_Drafts = 1 and then Sends = 0 and then Commits = 0);
            Conflict := False;
            Mode := Lost_Block_ACK;
            pragma Assert (Update (Base => "r") = Proton_Drive.SDK_HTTP_Failed, To_String (Diagnostic));
            pragma Assert (Update (Resume => False) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Update (Base => "r", Resume => False) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Update (Base => "wrong") /= Proton_Drive.SDK_Ok);
            pragma Assert (Revision_Drafts = 2 and then Sends = 1);
            Stale := True;
            pragma Assert (Pinned_Upload (Name) /= Proton_Drive.SDK_Ok);
            pragma Assert (Update /= Proton_Drive.SDK_Ok);
            Stale := False;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                                           Destination => Output, Resume => True, Action => Accounts.Upload)
                           /= Proton_Drive.SDK_Ok);
            pragma Assert (Drafts = 0 and then Sends = 1 and then Commits = 0);
            Mode := Lost_Commit_ACK;
            pragma Assert (Pinned_Upload (Name) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Draft_Inspected, "rev", Resumed => True);
            pragma Assert (Revision_Drafts = 2 and then Sends = 1 and then Commits = 0);
            pragma Assert (Update (Base => "r") = Proton_Drive.SDK_HTTP_Failed, To_String (Diagnostic));
            Mode := Already_Committed;
            pragma Assert (Update (Base => "rev") /= Proton_Drive.SDK_Ok);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                                           Destination => Output, Resume => True, Action => Accounts.Sync_File,
                                           Require_Missing => True) = Proton_Drive.SDK_Invalid_Config);
            --  Sync must recognize a revision checkpoint even when the
            --  server has already activated the revision.
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "missing.zip",
                                           Destination => Output, Resume => True, Action => Accounts.Sync_File)
                           = Proton_Drive.SDK_Not_Found);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                                           Destination => Output, Resume => True, Action => Accounts.Sync_File,
                                           Revision_ID => "wrong") /= Proton_Drive.SDK_Ok);
            pragma Assert (Ada.Directories.Exists (Output & ".proton-upload"));
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                                           Destination => Output, Resume => True, Action => Accounts.Sync_File,
                                           Revision_ID => "r") = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            pragma Assert (Revision_Drafts = 2 and then Sends = 2 and then Commits = 1 and then Reads = 2);
            pragma Assert (not Ada.Directories.Exists (Output & ".proton-upload"));
            Mode := Writing;
            pragma Assert (Update (Base => "r", Resume => False) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            pragma Assert (Revision_Drafts = 3 and then Drafts = 0 and then Sends = 4 and then Commits = 2);
            pragma Assert (Reads = 2 and then not Ada.Directories.Exists (Output & ".proton-upload"));
            Check_Report (Accounts.Revision_Added, "rev");
            pragma Assert (Report.Uploaded_Blocks = 2 and then Report.Reused_Blocks = 0);
            pragma Assert (not Report.Checkpoint_Retained);
            --  Replace the checkpoint during readback after the commit.
            --  Preserve the replacement and report the verified revision.
            Replace_Pin := To_Unbounded_String (Output & ".proton-upload");
            pragma Assert (Update (Base => "r") = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Revision_Added, "rev");
            pragma Assert (Report.Checkpoint_Retained and then Reads = 2 and then Commits = 3);
            pragma Assert (Project_Tools.Files.Read_Raw_File (Output & ".proton-upload") = "replacement");
            Ada.Directories.Delete_File (Output & ".proton-upload");
         end;
         declare
            use type Accounts.Sync_Plan;
            Local : constant String := Dir & "/preview.zip";
            Decision : aliased Accounts.Sync_Plan;
            Base : aliased Unbounded_String;
            function Preview (Path : String := Remote_Name; Action : Accounts.Drive_Action := Accounts.Sync_File;
                              Resume : Boolean := False; Required : String := ""; Missing : Boolean := False)
                              return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Path,
                               Destination => Local, Action => Action, Resume => Resume, Preview => Decision'Access,
                               Revision_ID => Required, Preview_Base => Base'Access, Require_Missing => Missing,
                               Report => Report'Access));
            function Sync (Path : String := Remote_Name; Resume : Boolean := False; Required : String := "";
                           Missing : Boolean := False)
                           return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Path,
                               Destination => Output, Resume => Resume, Action => Accounts.Sync_File,
                               Revision_ID => Required, Require_Missing => Missing, Report => Report'Access));
         begin
            Commits := 0;
            Revision_Drafts := 0;
            Sends := 0;
            Mode := Good;
            Plan := Over_Limit;
            Project_Tools.Files.Write_Raw_File (Local, Expected);
            if GNAT.OS_Lib.Directory_Separator = '/' then
               Stamp (Local);
               declare
                  Source : constant Accounts.Archive_State := Accounts.Inspect_Archive (Local);
                  Before : constant Natural := Calls;
               begin
                  Swap_Archive (Local);
                  pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                                 Destination => Local, Action => Accounts.Sync_File, Source => Source)
                                 = Proton_Drive.SDK_Invalid_Config);
                  pragma Assert (Calls = Before);
               end;
               Project_Tools.Files.Write_Raw_File (Local, Expected);
               Stamp (Local);
               Swap_Path := To_Unbounded_String (Local);
               pragma Assert (Preview = Proton_Drive.SDK_Invalid_Config and then Length (Swap_Path) = 0);
               pragma Assert (Length (Base) = 0 and then Revision_Drafts = 0);
               Project_Tools.Files.Write_Raw_File (Local, Expected);
            end if;
            pragma Assert (Preview (Action => Accounts.Upload) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Preview (Resume => True) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Preview = Proton_Drive.SDK_Ok and then Decision = Accounts.Unchanged and then Base = "r");
            Check_Report (Accounts.No_Transfer);
            Storage_Calls := 0;
            pragma Assert (Preview (Missing => True) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Preview (Required => "r", Missing => True) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Preview (Required => "old") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Preview (Required => "../r") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Preview (Action => Accounts.Sync_With_Parents, Required => "r")
                           = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Preview ("missing.zip", Required => "r") = Proton_Drive.SDK_Not_Found);
            pragma Assert (Storage_Calls = 0 and then Length (Base) = 0);
            Project_Tools.Files.Write_Raw_File (Local, "different");
            pragma Assert (Preview = Proton_Drive.SDK_Invalid_Config);
            Plan := Unreported;
            pragma Assert (Preview = Proton_Drive.SDK_Ok and then Decision = Accounts.Add_Revision);
            pragma Assert (Length (Diagnostic) = 0 and then Base = "r");
            pragma Assert (Preview ("missing.zip", Missing => True) = Proton_Drive.SDK_Ok
                           and then Decision = Accounts.Create_File);
            pragma Assert (Length (Base) = 0);
            pragma Assert (Preview ("missing/nightly.zip") = Proton_Drive.SDK_Not_Found);
            pragma Assert (Preview ("missing/nightly.zip", Accounts.Sync_With_Parents, Missing => True)
                           = Proton_Drive.SDK_Ok
                           and then Decision = Accounts.Create_Path_And_File);
            Mode := Bad_Block;
            pragma Assert (Preview = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Drafts = 0 and then Revision_Drafts = 0 and then Commits = 0 and then Sends = 0);
            pragma Assert (not Ada.Directories.Exists (Local & ".proton-upload.lock"));
            pragma Assert (not Ada.Directories.Exists (Local & ".proton-upload"));
            pragma Assert (Project_Tools.Files.Read_Raw_File (Local) = "different");
            Mode := Good;
            Plan := Over_Limit;
            Project_Tools.Files.Write_Raw_File (Output, Expected);
            pragma Assert (Sync = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Content_Matched, "r");
            Project_Tools.Files.Write_Raw_File (Output, [1 .. 262_145 => 'Z']);
            pragma Assert (Sync = Proton_Drive.SDK_Invalid_Config);
            Check_Report (Accounts.No_Transfer);
            Plan := Unreported;
            Mode := Bad_Block;
            Storage_Calls := 0;
            pragma Assert (Sync = Proton_Drive.SDK_Crypto_Unavailable and then Storage_Calls = 2);
            pragma Assert (Drafts = 0 and then Revision_Drafts = 0 and then Commits = 0);
            Mode := Good;
            Storage_Calls := 0;
            pragma Assert (Sync (Missing => True) = Proton_Drive.SDK_Invalid_Config);
            Stale := True;
            pragma Assert (Sync (Resume => True, Required => "r") = Proton_Drive.SDK_Invalid_Config);
            Stale := False;
            pragma Assert (Sync ("missing.zip", Required => "r") = Proton_Drive.SDK_Not_Found);
            pragma Assert (Storage_Calls = 0 and then Drafts = 0 and then Revision_Drafts = 0);
            pragma Assert (Sync (Resume => True, Required => "r") = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Revision_Added, "rev");
            pragma Assert (Revision_Drafts = 1 and then Drafts = 0 and then Commits = 1 and then Reads = 2);
            Revising := False;
            --  Another client claims the name after the last listing page.
            Conflict := True;
            pragma Assert (Sync ("nightly.zip", True, Missing => True) = Proton_Drive.SDK_HTTP_Failed);
            Conflict := False;
            pragma Assert (Drafts = 1 and then Revision_Drafts = 1 and then Commits = 1 and then Sends = 2);
            pragma Assert (not Ada.Directories.Exists (Output & ".proton-upload"));
            Drafts := 0;
            Mode := Lost_Block_ACK;
            pragma Assert (Sync ("nightly.zip", True, Missing => True)
                           = Proton_Drive.SDK_HTTP_Failed, To_String (Diagnostic));
            pragma Assert (Sync ("nightly.zip") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Sync ("nightly.zip", True, "r") /= Proton_Drive.SDK_Ok);
            Mode := Lost_Commit_ACK;
            pragma Assert (Sync ("nightly.zip", True, Missing => True) = Proton_Drive.SDK_HTTP_Failed);
            Check_Report (Accounts.No_Transfer);
            Mode := Already_Committed;
            pragma Assert (Sync ("nightly.zip", True, Missing => True)
                           = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Commit_Confirmed, "rev", Resumed => True);
            pragma Assert (Report.Reused_Blocks = 2 and then Report.Uploaded_Blocks = 0);
            pragma Assert (not Report.Checkpoint_Retained);
            pragma Assert (Drafts = 1 and then Commits = 2 and then Reads = 2);
            Mode := Lost_Block_ACK;
            pragma Assert (Sync ("next.zip", True) = Proton_Drive.SDK_HTTP_Failed);
            Check_Report (Accounts.No_Transfer);
            Mode := Resume_Draft;
            pragma Assert (Pinned_Upload ("next.zip", Inspect => False) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.File_Created, "rev", Resumed => True);
            pragma Assert (Report.Reused_Blocks = 1 and then Report.Uploaded_Blocks = 1);
            pragma Assert (not Report.Checkpoint_Retained);
            pragma Assert (Drafts = 2 and then Commits = 3 and then Reads = 2);
            pragma Assert (not Ada.Directories.Exists (Output & ".proton-upload"));
         end;
         declare
            Trial : Accounts.Account;
            Vault : constant String := Dir & "/renewed";
            Saves : Natural := 0;
            procedure Persist (Updated : in out Accounts.Account) is
               Error : Unbounded_String;
            begin
               pragma Assert (Attempts = 1 and then Rotations = 1 and then Accounts.Refreshed (Updated));
               Saves := Saves + 1;
               if Expiry = Reject_Retry then
                  pragma Assert (Accounts.Save (Vault, "local", Updated, Error, Replacing => True));
               elsif Expiring = Accounts.Commit then
                  --  A different session file must survive a failed rotation save.
                  Project_Tools.Files.Write_Raw_File (Vault, "other file");
                  pragma Assert (not Accounts.Save (Vault, "local", Updated, Error, Replacing => True));
               end if;
            end Persist;
            function Expire (Op : Accounts.Endpoint; Fault : Expiry_Case) return Proton_Drive.SDK_Status is
            begin
               Trial := Item;
               Saves := 0;
               if Fault = Reject_Retry then
                  pragma Assert (Accounts.Save (Vault, "local", Trial, Diagnostic));
               end if;
               Expiry := Fault;
               Expiring := Op;
               Rotations := 0;
               Attempts := 0;
               if Op in Accounts.Commit | Accounts.Send_Block then
                  Mode := Writing;
                  return Mock.Bootstrap (Trial, Diagnostic, "fixture-password", Remote_Path => "renew.zip",
                                         Destination => Output, Action => Accounts.Upload, Report => Report'Access,
                                         On_Refresh => Persist'Access);
               end if;
               Mode := Good;
               return Mock.Bootstrap (Trial, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                      Destination => Output, Action => Accounts.Verify_File,
                                      On_Refresh => Persist'Access);
            end Expire;
         begin
            pragma Assert (Expire (Accounts.Links, Foreign_User) = Proton_Drive.SDK_HTTP_Failed);
            pragma Assert (Attempts = 1 and then Rotations = 1 and then not Accounts.Refreshed (Trial));
            pragma Assert (Saves = 0);
            pragma Assert (Expire (Accounts.Links, Reject_Retry) = Proton_Drive.SDK_Provider_Missing);
            pragma Assert (Attempts = 2 and then Rotations = 1 and then Accounts.Refreshed (Trial));
            pragma Assert (Saves = 1);
            pragma Assert (Accounts.Load (Vault, "local", Trial, Diagnostic));
            pragma Assert (Mock.Revoke (Trial, Diagnostic) = Proton_Drive.SDK_Ok);
            Sign_Outs := 0;
            pragma Assert (Expire (Accounts.Revision, Renew) = Proton_Drive.SDK_Content_Mismatch);
            pragma Assert (Attempts > 2 and then Rotations = 1 and then Accounts.Refreshed (Trial));
            Commits := 0;
            Sends := 0;
            pragma Assert (Expire (Accounts.Send_Block, Renew) = Proton_Drive.SDK_Provider_Missing);
            pragma Assert (Attempts = 1 and then Rotations = 0 and then not Accounts.Refreshed (Trial));
            pragma Assert (Saves = 0);
            pragma Assert (Expire (Accounts.Commit, Renew) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            pragma Assert (Attempts = 2 and then Rotations = 1 and then Accounts.Refreshed (Trial));
            pragma Assert (Commits = 1 and then Sends = 2 and then Reads = 2);
            Check_Report (Accounts.File_Created, "rev");
            pragma Assert (Saves = 1 and then Project_Tools.Files.Read_Raw_File (Vault) = "other file");
            if GNAT.OS_Lib.Directory_Separator = '/' then
               Stamp (Output);
               Swap_Path := To_Unbounded_String (Output);
               Swap_On := Accounts.Rotate;
               pragma Assert (Expire (Accounts.Commit, Renew) = Proton_Drive.SDK_Invalid_Config);
               pragma Assert (Attempts = 1 and then Rotations = 1 and then Commits = 1 and then Length (Swap_Path) = 0);
               Check_Report (Accounts.No_Transfer);
               Expiry := Normal;
               Swap_Path := To_Unbounded_String (Output);
               Swap_On := Accounts.Reserve_Block;
               Sends := 0;
               pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "renew.zip",
                                              Destination => Output, Action => Accounts.Upload)
                              = Proton_Drive.SDK_Invalid_Config);
               pragma Assert (Length (Swap_Path) = 0 and then Sends = 0 and then Commits = 1);
            end if;
            Expiry := Normal;
         end;
         --  Seek over the hole on Unix and stop at the first storage POST.
         if GNAT.OS_Lib.Directory_Separator = '/' then
            declare
               package IO renames Ada.Streams.Stream_IO;
               Archive : IO.File_Type;
               Large : constant String := Dir & "/large.zip";
            begin
               IO.Create (Archive, IO.Out_File, Large);
               IO.Set_Index (Archive, 4_294_967_297);
               IO.Write (Archive, [1 => 1]);
               IO.Close (Archive);
               Mode := Large_Archive;
               pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "large.zip",
                                              Destination => Large, Action => Accounts.Upload)
                              = Proton_Drive.SDK_HTTP_Failed and then Large_Block_Seen, To_String (Diagnostic));
               Ada.Directories.Delete_File (Large);
            end;
         end if;
         declare
            function Move (Action : Accounts.Drive_Action; Expected : String := "") return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "offline-folder-hash-key",
                               Action => Action, Revision_ID => Expected, Report => Report'Access));
         begin
            Mode := Trashing;
            pragma Assert (Move (Accounts.Inspect_Trash) = Proton_Drive.SDK_Ok);
            Check_Report (Accounts.Trash_Inspected, "r");
            pragma Assert (Move (Accounts.Inspect_Trash, "r") = Proton_Drive.SDK_Ok);
            Check_Report (Accounts.Trash_Inspected, "r");
            Stale := True;
            pragma Assert (Move (Accounts.Trash_File, "r") = Proton_Drive.SDK_Invalid_Config);
            Check_Report (Accounts.No_Transfer);
            pragma Assert (Move (Accounts.Inspect_Trash, "r") = Proton_Drive.SDK_Invalid_Config);
            Stale := False;
            pragma Assert (Move (Accounts.Trash_File, "bad/id") = Proton_Drive.SDK_Invalid_Config);
            Mode := Listing;
            pragma Assert (Move (Accounts.Inspect_Trash) /= Proton_Drive.SDK_Ok);
            pragma Assert (Trash_Calls = 0);
            Mode := Trashing;
            pragma Assert (Move (Accounts.Trash_File, "r") = Proton_Drive.SDK_Ok and then Trash_Calls = 1);
         end;
         for Test in Trashing .. Wrong_Link loop
            Mode := Test;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password",
                                           Remote_Path => "offline-folder-hash-key", Action => Accounts.Trash_File)
                           = (if Mode = Trashing then Proton_Drive.SDK_Ok else Proton_Drive.SDK_HTTP_Failed));
         end loop;
         Mode := Listing;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password",
                                        Remote_Path => "offline-folder-hash-key", Action => Accounts.Trash_File)
                        /= Proton_Drive.SDK_Ok and then Trash_Calls = 3);
         Mode := Trashing;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "abc",
                                        Action => Accounts.Restore_Trash) = Proton_Drive.SDK_Ok);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "bad/id",
                                        Action => Accounts.Restore_Trash) = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "offline-folder-hash-key",
                                        Destination => "renamed.zip", Action => Accounts.Move_File)
                        = Proton_Drive.SDK_Ok);
         Mode := Wrong_Link;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "abc",
                                        Action => Accounts.Restore_Trash) = Proton_Drive.SDK_HTTP_Failed);
         Mode := Good;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password",
                                        Remote_Path => "offline-folder-hash-key/offline-folder-hash-key",
                                        Destination => "offline-folder-hash-key", Action => Accounts.Move_File)
                        = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password",
                                        Remote_Path => "offline-folder-hash-key/offline-folder-hash-key",
                                        Destination => "renamed.zip", Action => Accounts.Move_File)
                        = Proton_Drive.SDK_Ok and then Trash_Calls = 6);
      end;
      declare
         Saved : Accounts.Account := Item;
         File : constant String := Dir & "/logout";
      begin
         pragma Assert (Accounts.Save (File, "local", Saved, Diagnostic));
         pragma Assert (Mock.Logout_File (File, "wrong", Diagnostic) = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Sign_Outs = 0 and then Length (Diagnostic) > 0);
         Logout_Mode := Refused;
         pragma Assert (Mock.Logout_File (File, "local", Diagnostic) = Proton_Drive.SDK_HTTP_Failed);
         pragma Assert (Sign_Outs = 1 and then Length (Diagnostic) > 0 and then Ada.Directories.Exists (File));
         Logout_Mode := Expired;
         Sign_Outs := 0;
         pragma Assert (Mock.Logout_File (File, "local", Diagnostic) = Proton_Drive.SDK_Provider_Missing);
         pragma Assert (Sign_Outs = 2 and then Ada.Directories.Exists (File));
         --  A stale writer must not overwrite the rotated credentials.
         pragma Assert (not Accounts.Save (File, "local", Saved, Diagnostic, Replacing => True));
         Logout_Mode := Confirmed;
         pragma Assert (Mock.Logout_File (File, "local", Diagnostic) = Proton_Drive.SDK_Ok);
         pragma Assert (Sign_Outs = 3 and then Length (Diagnostic) = 0 and then not Ada.Directories.Exists (File));
         pragma Assert (Accounts.Save (File, "local", Saved, Diagnostic));
         Logout_Mode := Changed;
         Changed_Path := To_Unbounded_String (File);
         pragma Assert (Mock.Logout_File (File, "local", Diagnostic) = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Project_Tools.Files.Read_Raw_File (File) = "other file");
      end;
      declare
         Data : String := Project_Tools.Files.Read_Raw_File (Path);
      begin
         pragma Assert (Ada.Strings.Fixed.Index (Data, "replacement") = 0);
         Data (Data'Last) := (if Data (Data'Last) = '0' then '1' else '0');
         Project_Tools.Files.Write_Raw_File (Path, Data);
         pragma Assert (not Accounts.Load (Path, "test-only", Item, Diagnostic));
      end;
      Project_Tools.Files.Delete_Tree (Dir);
   end;
   CryptoLib.Random.Initialize_Failing (Random);
   pragma Assert (not Generate (Modulus));
   declare
      package PGP renames Proton_Drive.OpenPGP;
      Key : PGP.Key;
      Token : Unbounded_String;
      Password : constant String := SRP.Key_Password ("fixture-password", "MDEyMzQ1Njc4OWFiY2RlZg==");
      Altered : String := Token_Armor;
   begin
      pragma Assert (Password = "sKV1cun337MgaP1qKKpE69KiujX8Hga");
      pragma Assert (not PGP.Unlock (Key_Armor, "wrong", Key));
      pragma Assert (not PGP.Open_Token (Key, Token_Armor, Token) and then Length (Token) = 0);
      pragma Assert (PGP.Unlock (Key_Armor, Password, Key));
      declare
         Manifest : constant Unbounded_String := 2_097_152 * 'm';
         Signature : constant String := PGP.Writer.Sign (Key, To_String (Manifest));
      begin
         pragma Assert (PGP.Verify (Key, To_String (Manifest), Signature));
      end;
      pragma Assert (PGP.Verify (Key, "offline-address-token", Sig_Armor));
      pragma Assert (not PGP.Verify (Key, "changed", Sig_Armor));
      pragma Assert (PGP.Open_Token (Key, Token_Armor, Token));
      pragma Assert (Token = "offline-address-token");
      pragma Assert (PGP.Open_Signed (Key, Key, Hash_Armor, Token) and then Token = "offline-folder-hash-key");
      pragma Assert (not PGP.Open_Signed (Key, Key, Token_Armor, Token) and then Length (Token) = 0);
      pragma Assert (not PGP.Open_Token (Key, Hash_Armor, Token) and then Length (Token) = 0);
      Altered (210) := (if Altered (210) = 'A' then 'B' else 'A');
      pragma Assert (not PGP.Open_Token (Key, Altered, Token) and then Length (Token) = 0);
      PGP.Clear (Key);
      pragma Assert (not PGP.Open_Token (Key, Token_Armor, Token) and then Length (Token) = 0);
   end;
   Ada.Text_IO.Put_Line ("Proton native authentication tests passed");
end Backup_Proton_Native_Tests;
