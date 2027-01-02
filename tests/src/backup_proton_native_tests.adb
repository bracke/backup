with Proton_Drive.Multipart;
with Proton_Drive.Transparency;
with Http_Client.Crypto;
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
   Historical, Historical_User, Inactive : Boolean := False;
   Foreign_Share, Joined, Rotated_Upload : Boolean := False;
   Sent_Invite, Invite_Packet, Invite_Signature : Unbounded_String;
   Recipient_Keys : Proton_Drive.OpenPGP.Writer.Node_Data;
   Recipient_Token : Unbounded_String;
   Rotated_Signature, Extra_Address : Unbounded_String;
   Revision_Author : Unbounded_String := To_Unbounded_String ("fixture@example.invalid");
   Contributor_Manifest : Unbounded_String;
   --  Primary and self-certified user ID from the OpenPGP.js fixture above.
   Creator_Email : constant String := "fixture@example.invalid";
   Creator_Public : constant String :=
     "-----BEGIN PGP PUBLIC KEY BLOCK-----" & ASCII.LF & ASCII.LF
     & "xjMEazVhKRYJKwYBBAHaRw8BAQdAR3WWj2ACzUO+G3vN5nWkjISKQ246yKE8" & ASCII.LF
     & "kytWSzLDLBHNIU9mZmxpbmUgPGZpeHR1cmVAZXhhbXBsZS5pbnZhbGlkPsLA" & ASCII.LF
     & "EwQTFgoAhQWCazVhKQMLCQcJED/THWRGlzGGRRQAAAAAABwAIHNhbHRAbm90" & ASCII.LF
     & "YXRpb25zLm9wZW5wZ3Bqcy5vcmcVP4GjM4wHdM0oJDWP7CFGpkWExPOCUo+2" & ASCII.LF
     & "qCAQShzDWQUVCggODAQWAAIBAhkBApsDAh4BFiEE7EaaF47KsTLZdLesP9Md" & ASCII.LF
     & "ZEaXMYYAAKxPAP9skA2nopsBJlrZ9jwbRZrGTr/z+RanuoMPf903EOC/0QEA" & ASCII.LF
     & "wO0E9krgU0WSoKGK+RVKqyp1s3DJz+1EnJUj5MrB4gQ=" & ASCII.LF
     & "-----END PGP PUBLIC KEY BLOCK-----";
   --  Public interoperability vector from ProtonMail/WebClients,
   --  packages/key-transparency/tests/verifyKeys.test.ts (sklWithV6Key).
   Mixed_Email : constant String := "skl-test@hawking.proton.black";
   Mixed_Pin : constant String := "4b4f9b2835d7c629e1a544efc1a438bcc21845ce";
   Mixed_Legacy : constant String :=
     "-----BEGIN PGP PUBLIC KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xjMEZ69jwxYJKwYBBAHaRw8BAQdA9UUu1JfqEjhKROFhPthl/Fs/lUfh0/8/" & ASCII.LF
     & "Cok/5HCh0ibNPXNrbC10ZXN0QGhhd2tpbmcucHJvdG9uLmJsYWNrIDxza2wt" & ASCII.LF
     & "dGVzdEBoYXdraW5nLnByb3Rvbi5ibGFjaz7CwBEEExYKAIMFgmevY8MDCwkH" & ASCII.LF
     & "CZDBpDi8whhFzkUUAAAAAAAcACBzYWx0QG5vdGF0aW9ucy5vcGVucGdwanMu" & ASCII.LF
     & "b3JnqIarsigu7v6gNekLjzLMkXF5vlptVNZ1Cq2kWx55ZDMDFQoIBBYAAgEC" & ASCII.LF
     & "GQECmwMCHgEWIQRLT5soNdfGKeGlRO/BpDi8whhFzgAAxToA/A/LjXe6w/m3" & ASCII.LF
     & "dFSRFgr5peaoDreY/bLxWZUGnstYOEtGAP0QnpuBmLKgFCRnmcQMA4ceP64r" & ASCII.LF
     & "pYy/DzkYDdLNFL9yBs44BGevY8MSCisGAQQBl1UBBQEBB0DNXGAnaETSAIO5" & ASCII.LF
     & "6WgaU6Kn76DvfHU4+6r3QW3PFRz/JgMBCAfCvgQYFgoAcAWCZ69jwwmQwaQ4" & ASCII.LF
     & "vMIYRc5FFAAAAAAAHAAgc2FsdEBub3RhdGlvbnMub3BlbnBncGpzLm9yZ+w2" & ASCII.LF
     & "TBxKG2xlJrU3mFN+Oob/OVySMlOeQPCovbadiQwKApsMFiEES0+bKDXXxinh" & ASCII.LF
     & "pUTvwaQ4vMIYRc4AAEShAP97V6EAZrmN6Nyy+a7s6UxltY51RmYjMTLsYqiu" & ASCII.LF
     & "lIIEYgD6AlCqOCRwc0JaEruepagkqP4d+bvgS3JPeEUVUbk1XAk=" & ASCII.LF
     & "=2qeD" & ASCII.LF
     & "-----END PGP PUBLIC KEY BLOCK-----";
   Mixed_Modern : constant String :=
     "-----BEGIN PGP PUBLIC KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xioGZ69lHRsAAAAgVKlx8eYAIOBVBVpxPNqsLnus1dGQ7jPHBrF2H24CTy7C" & ASCII.LF
     & "rQYfGwoAAAA+BYJnr2UdAwsJBwUVCggODAQWAAIBApsDAh4BIqEGG/XMiDtn" & ASCII.LF
     & "fzWcO7DzDGBjPqzIWo3M5+R/Mc1MMXo6BhMAAAAACkMgAdsvZQOpYhY0HziO" & ASCII.LF
     & "IYxdsJEdXayCBPZjAWj0ogZ9Y4lgiPZBloC2Fi8xT55ojSot+cbDHxZGGLdc" & ASCII.LF
     & "Po+cyidAk9vgc2dsuJswWsaEaRyQVZ4NVEkXjLi4ennFLlH7RBkDzT1za2wt" & ASCII.LF
     & "dGVzdEBoYXdraW5nLnByb3Rvbi5ibGFjayA8c2tsLXRlc3RAaGF3a2luZy5w" & ASCII.LF
     & "cm90b24uYmxhY2s+wpsGExsKAAAALAWCZ69lHQIZASKhBhv1zIg7Z381nDuw" & ASCII.LF
     & "8wxgYz6syFqNzOfkfzHNTDF6OgYTAAAAAHOdINNMw/Tct0I36gNQj+bt6xYM" & ASCII.LF
     & "brtF7eboTkYe98fYVCOY7JzmrBaMNnvKPjoERvLbFOSFRlruA2SLAOyl07Wj" & ASCII.LF
     & "bG9dVKqLWYv/f37LFFMDnEaL6C2tL7KSL5Ptz9MflW7kAM4qBmevZR0ZAAAA" & ASCII.LF
     & "IPB/B5bC0WUsrIc1IequM/MqcH//zOngora2+qzMp0hywpsGGBsKAAAALAWC" & ASCII.LF
     & "Z69lHQKbDCKhBhv1zIg7Z381nDuw8wxgYz6syFqNzOfkfzHNTDF6OgYTAAAA" & ASCII.LF
     & "ABMtIOoLxS/VsxYF/D5UDAXKa7sIzkybB8rlCKMa0LAwjScEdLOntdgoYTrL" & ASCII.LF
     & "JknRI+Y5byS70CAWAGoFYHIDQGevwX6G4WSIscmKhb+4m9gNR8CkzBw5Dt6X" & ASCII.LF
     & "0nC7mZbkbLkHBA==" & ASCII.LF
     & "-----END PGP PUBLIC KEY BLOCK-----";
   Mixed_Signature : constant String :=
     "-----BEGIN PGP SIGNATURE-----" & ASCII.LF
     & "Version: ProtonMail" & ASCII.LF
     & "" & ASCII.LF
     & "wsAvBAEWCgChBYJnr2VZCZDBpDi8whhFzjMUgAAAAAARABljb250ZXh0QHBy" & ASCII.LF
     & "b3Rvbi5jaGtleS10cmFuc3BhcmVuY3kua2V5LWxpc3RFFAAAAAAAHAAgc2Fs" & ASCII.LF
     & "dEBub3RhdGlvbnMub3BlbnBncGpzLm9yZzqHk+UJXoZrMschgzGlL09pOtox" & ASCII.LF
     & "ZPmbV9Cw4teP9l8rFiEES0+bKDXXxinhpUTvwaQ4vMIYRc4AAMvvAP0Ru1w7" & ASCII.LF
     & "/wBl6//4o3Id0ND7gcLLfp9lXvwsOqVtid3FcAEAi7DqhFcmfPIklt2IETE3" & ASCII.LF
     & "iZVaSY1lg6jgWJ5WwWYNPgjCwAwGARsKAAAAXQWCZ69lWTMUgAAAAAARABlj" & ASCII.LF
     & "b250ZXh0QHByb3Rvbi5jaGtleS10cmFuc3BhcmVuY3kua2V5LWxpc3QioQYb" & ASCII.LF
     & "9cyIO2d/NZw7sPMMYGM+rMhajczn5H8xzUwxejoGEwAAAACGdCCy+F1Npi4v" & ASCII.LF
     & "XzevIYpUf8FTmaPslAe5YenLy89CS0wTnzVC6jNMCc2Z2KCLxGKS8tsqsjEr" & ASCII.LF
     & "2vrKRNtiyLxb+brpXFN3AFI4FlgJfhw7kmTF0lKVmAxKEgGmUQ9wsho+7gQ=" & ASCII.LF
     & "=irHr" & ASCII.LF
     & "-----END PGP SIGNATURE-----";
   Mixed_Data : constant String :=
     "[{""Primary"":1,""Flags"":3,""Fingerprint"":""4b4f9b2835d7c629e1a544efc1a438b"
     & "cc21845ce"",""SHA256Fingerprints"":[""dfb6288abc061d287c362df18be5cffa4f90"
     & "d92a4ec06a30ea44668747c3e63b"",""82d0f72cccede7187dd98ed96d36ea021d4944a"
     & "030ebf594ee9e03201a8c3183""]},{""Primary"":1,""Flags"":3,""Fingerprint"":""1bf"
     & "5cc883b677f359c3bb0f30c60633eacc85a8dcce7e47f31cd4c317a3a0613"",""SHA256"
     & "Fingerprints"":[""1bf5cc883b677f359c3bb0f30c60633eacc85a8dcce7e47f31cd4c"
     & "317a3a0613"",""762d96c87a3d8719ed83a9fc814d6ee31ec3459b6ebc3c7a349ad47b5"
     & "bb26500""]}]";
   Companion : Unbounded_String := To_Unbounded_String (Mixed_Modern);
   Mixed_V6_Pin : constant String := "1bf5cc883b677f359c3bb0f30c60633eacc85a8dcce7e47f31cd4c317a3a0613";
   --  Disposable Ed25519 public certificate and two signatures over identical
   --  list data, created one second apart using Node's crypto module.
   Modern_Email : constant String :=
     "modern@example.invalid";
   Modern_Pin : constant String :=
     "b687a609a1740546d6783dbbe996773971b6008f8aa5549a3a6e1b9bb76ed83d";
   Modern_Public : constant String :=
     "-----BEGIN PGP PUBLIC KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xioGZ7ZLABsAAAAgZ5VTtr6MlOqseTPUw9SGWplV4V8MiAEUjOh+Avob4LbC" & ASCII.LF
     & "mwYfGwoAAAAsBYJntksAIqEGtoemCaF0BUbWeD276ZZ3OXG2AI+KpVSaOm4b" & ASCII.LF
     & "m7du2D0CmwMAAAAAewAgJqeCMhqvGSAJJFGvnbUJCbHleT3g2B4F6q4r3fRn" & ASCII.LF
     & "fry9Fm2eaFbnMM2F71Gacgn+WF5TiogQdQDV7aoblGTU1FUYLP2aDg/0gkM7" & ASCII.LF
     & "UgttoQ8uUPydw1LIHj7m5cKtku4BzRZtb2Rlcm5AZXhhbXBsZS5pbnZhbGlk" & ASCII.LF
     & "wpgGExsKAAAAKQWCZ7ZLACKhBraHpgmhdAVG1ng9u+mWdzlxtgCPiqVUmjpu" & ASCII.LF
     & "G5u3btg9AAAAACBfIH4zA57Rgz/0NyIqLQm46Sr//bv51/kO/DfmHCqZlLzE" & ASCII.LF
     & "vhJzdvtYktt3uI+ABZCQ5J0wrz5bjV++U7+01NKmguajaycaghGQI+c1dLAB" & ASCII.LF
     & "7+Kj92CywPlXsjtUJu71JyNgBQ==" & ASCII.LF
     & "-----END PGP PUBLIC KEY BLOCK-----";
   Modern_Data : constant String :=
     "[{""Primary"":1,""Flags"":3,""Fingerprint"":""b687a609a1740546d6783dbbe996773"
     & "971b6008f8aa5549a3a6e1b9bb76ed83d"",""SHA256Fingerprints"":[""b687a609a174"
     & "0546d6783dbbe996773971b6008f8aa5549a3a6e1b9bb76ed83d""]}]";
   Modern_Signature : constant String :=
     "-----BEGIN PGP SIGNATURE-----" & ASCII.LF
     & "" & ASCII.LF
     & "wpgGARsKAAAAKQWCZ7ZLAiKhBraHpgmhdAVG1ng9u+mWdzlxtgCPiqVUmjpu" & ASCII.LF
     & "G5u3btg9AAAAANofIEGXeGPBFj/+HHUHA9tUeByorl+6Q8cYXDAyQBmjcK7R" & ASCII.LF
     & "3wckLYTtWCst/WEKTWHHkFFNFAMgZfpoMkCqe/BNrRRGLshN+DmQlOYacvHJ" & ASCII.LF
     & "UUbLQ62M798EeUMulqAmTFMbBQ==" & ASCII.LF
     & "-----END PGP SIGNATURE-----";
   Modern_Previous : constant String :=
     "-----BEGIN PGP SIGNATURE-----" & ASCII.LF
     & "" & ASCII.LF
     & "wpgGARsKAAAAKQWCZ7ZLASKhBraHpgmhdAVG1ng9u+mWdzlxtgCPiqVUmjpu" & ASCII.LF
     & "G5u3btg9AAAAAPpKIJtaHiZaM8zVDwvl+c1g5z8C1pXbc0QsuM9ojglVLjhV" & ASCII.LF
     & "JE+UFr3oWtJ/AoHH5VITSZt21Vmrp7XS/cIPRtOnrv3airkdNYdSovSrOZwA" & ASCII.LF
     & "CV3vhjNU7EtiigQC2CCWStt4Dg==" & ASCII.LF
     & "-----END PGP SIGNATURE-----";
   --  Independent Node crypto fixtures signed by a disposable v6 address
   --  and encrypted to the legacy fixture's public Curve25519 subkey.
   Reader_Email : constant String := "reader@example.invalid";
   Reader_Public : constant String :=
     "-----BEGIN PGP PUBLIC KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xioGZ7ZLABsAAAAg4ExvmJQKva+rk5aYKCHlYG7TShbqKb6h4ML1IdH9/AzC" & ASCII.LF
     & "mwYfGwoAAAAsBYJntksAIqEGqwGtgLxhxeLu+p9lIzOcG9l0Z/xphraFyEMM" & ASCII.LF
     & "StyaDpwCmwMAAAAA914gJ5Hz13wMxsqRVr3x8rGehoCkCaVkkX6vlQjkhfc1" & ASCII.LF
     & "L7DOmyL3sVnMe0tk0Z89wrb3VHVTJzNxqRCn7tcHqvhQ3+eAZ8IPBqvs5xLa" & ASCII.LF
     & "SfCsvfCFkexjINX6vfq9uUdTT8cPzRZyZWFkZXJAZXhhbXBsZS5pbnZhbGlk" & ASCII.LF
     & "wpgGExsKAAAAKQWCZ7ZLACKhBqsBrYC8YcXi7vqfZSMznBvZdGf8aYa2hchD" & ASCII.LF
     & "DErcmg6cAAAAAIJrIEqAgCx7jEbuVNh6LxAN5b/2O27Q4qX5A470IBjRb02S" & ASCII.LF
     & "Bvn3YRQROcWuaiZ3eB6VThcmRIoDN4L41/ilSBQh38B8mWzdvaaAbMUx7UJP" & ASCII.LF
     & "PmLU/lJO/3e3z8aC5hBfXL5rAw==" & ASCII.LF
     & "-----END PGP PUBLIC KEY BLOCK-----";
   Reader_Signature : constant String :=
     "-----BEGIN PGP SIGNATURE-----" & ASCII.LF
     & "" & ASCII.LF
     & "wpgGABsKAAAAKQWCZ7ZLACKhBqsBrYC8YcXi7vqfZSMznBvZdGf8aYa2hchD" & ASCII.LF
     & "DErcmg6cAAAAAGSiIBvp69Y8MI4U4mQJiH6GivgutimO+pLvp8ooXN5jr8s3" & ASCII.LF
     & "Mx2lGzyOHz89EJB3sMUAg6+7IbPewi8S7CLBWme7clsJUrKuBqk5Tlh28QKT" & ASCII.LF
     & "6MOOxS753RgAxlyTfwo1Nw1VCQ==" & ASCII.LF
     & "-----END PGP SIGNATURE-----";
   Reader_Message : constant String :=
     "-----BEGIN PGP MESSAGE-----" & ASCII.LF
     & "" & ASCII.LF
     & "wV4DUAsaX3Y7kUcSAQdAqsoqZa/+O+ejxwWp2O06PJ2wxnqGirG063nSX8lP" & ASCII.LF
     & "XU8w9MNuuVGfRLUp35wqygTtaD7XF+epDlB9sD5agyvdIMMm3tjLOxQrNMqc" & ASCII.LF
     & "NKbUKqGE0sBiAQjoyM5hTur6A0vRdsnqwlBpXAyYx/myvg0bEl5EDB50zcdR" & ASCII.LF
     & "hHiKd6Kx0FoU5qgAPik/9zw4y4DUaB7uPV882SxqLOBsKMudExyLkeq62mZ4" & ASCII.LF
     & "aqh1A+Si5hwT90Iv4SwjRnqQg3zYBNV4Qy5If11IWql3KLG9mNLvO2l7NXb6" & ASCII.LF
     & "QkWKQ8YC6YQAbNS4oDLI/CHrkpxjMjhXtQ+gtC/XsgVinBiAvWzVm0rmyTCK" & ASCII.LF
     & "hFHth3txzEoCQPn2E+aucWpf5woQq+defl8GXbTYrcrht0YX67dOS6nb5V/D" & ASCII.LF
     & "bQ4xKdyCxcpDoA4Y8eAv84XLkJiTK0IuTgYtYRIq+48GeFBRh3gr/hFl8s/s" & ASCII.LF
     & "OxBzEGgh8G+GzJMwm3alpZ4/msjMS3VAReveq4M=" & ASCII.LF
     & "-----END PGP MESSAGE-----";
   Reader_Bad_Salt : constant String :=
     "-----BEGIN PGP MESSAGE-----" & ASCII.LF
     & "" & ASCII.LF
     & "wV4DUAsaX3Y7kUcSAQdAqsoqZa/+O+ejxwWp2O06PJ2wxnqGirG063nSX8lP" & ASCII.LF
     & "XU8w9MNuuVGfRLUp35wqygTtaD7XF+epDlB9sD5agyvdIMMm3tjLOxQrNMqc" & ASCII.LF
     & "NKbUKqGE0sBiAUjrLZlL5H/7dIv/YzBDCGcS1Mxzs4AV6aTSY+jM9Vioc1MI" & ASCII.LF
     & "V/OyoIkqjBVf8PTtBpRGYUw2rE0LSJi53NQ847Q2XUYQFC/Wt9knZDyK+QAR" & ASCII.LF
     & "/nMCVNu+oXpEsh1gHqPH7qtWS44m8jM8MdT9/qo8UOdeoPAAeiga2ueqzDi1" & ASCII.LF
     & "SGXOLddCQs5vG65InkDykjyYxB7MOyhBxTHXug7PWMadcRZoUYgZjnXDathI" & ASCII.LF
     & "pqygVJWwFRiMmDt5Q2+Abc4C+eXlaMoiNm66rJjn8O5xHZTPbg1FYino46KM" & ASCII.LF
     & "ndnwvfShnQ4wV1N+YKhEORzC0iBOamSi+hD9Wg1I0wYjE2wWsn120Rg8fNg9" & ASCII.LF
     & "JOdc1xkQ6RUnYOfFZC/+C2vkTdTXlTgeRwV5XB0=" & ASCII.LF
     & "-----END PGP MESSAGE-----";
   Reader_Invitation : constant String :=
     "wV4DUAsaX3Y7kUcSAQdAqsoqZa/+O+ejxwWp2O06PJ2wxnqGirG063nSX8lPXU8w9MNuuV"
     & "GfRLUp35wqygTtaD7XF+epDlB9sD5agyvdIMMm3tjLOxQrNMqcNKbUKqGE";
   Reader_Inviter_Signature : constant String :=
     "wsANBgAbCgAAAF4Fgme2SwAioQarAa2AvGHF4u76n2UjM5wb2XRn/GmGtoXIQwxK3JoOnD"
     & "QUgAAAAAARABpjb250ZXh0QHByb3Rvbi5jaGRyaXZlLnNoYXJlLW1lbWJlci5pbnZpdGVy"
     & "AAAAABn5IBvp69Y8MI4U4mQJiH6GivgutimO+pLvp8ooXN5jr8s3e1zS5YmjDjbiuZBy9o"
     & "hUy7u0oNaowWXQ/ZLRI4Qxzmxq0d+iGVvVUXLxmOm3mjpGMVAY6h0j62R1CM+l9uQRDw==";
   --  Disposable Node crypto fixture. The primary uses SHA-256 S2K and
   --  the X25519 subkey uses SHA-512 S2K. Both use AES-256 CFB protection.
   --  Direct key signatures advertise version 2 SEIPD and AES-256-GCM.
   V6_Private : constant String :=
     "-----BEGIN PGP PRIVATE KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xX0GZ7ZLABsAAAAgsurARqfz5VyBO1/r5xLQ/eAszKHz0sYjnv8qZOECFqL+" & ASCII.LF
     & "HgkLAwhBDnGzxPsuzwDQ9Pd6gllrTpN5CT/eKqQIkv3QoYNWedKQTBZsNqoh" & ASCII.LF
     & "J29ApWysMAgaMjZsT89FzIX3ALpIj09S1oKDNStaJgzWUsSaEMKiBh8bCgAA" & ASCII.LF
     & "ADMFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKb" & ASCII.LF
     & "AwIeCQMnCQMAAAAANXEgUZZblF8NxB+jvwkQi7Y0gv9/Uh6+H74go3wutVoR" & ASCII.LF
     & "xLFPsAdlT4xQ22O1Vs1vljmIhC7VLQizhW6+J8O9it0zQpxhSIGmG/0yBltc" & ASCII.LF
     & "X20fYGDqQnlYVRqFXwl6PxWZTSINzRZyZWFkZXJAZXhhbXBsZS5pbnZhbGlk" & ASCII.LF
     & "wpgGExsKAAAAKQWCZ7ZLACKhBl8AHwtSvamz+s1WYRFs12C8KaDuRUTgJbqM" & ASCII.LF
     & "wbzZ1A4rAAAAAHqbIDfOrXjeJqu9neV0zmZ3/HHABOqLPpH3Q/0Kbf8ZdLjf" & ASCII.LF
     & "RrNjllj3i41pgpnjcYP+ZHf8s9AnfEJtyYYuevL3fGJDs7x2SaYvyqHTHnT5" & ASCII.LF
     & "BuFikNusHRWJSQbG2NxUYbkqAcd9Bme2SwAZAAAAIBk60yaO2gbTIDS+CvIU" & ASCII.LF
     & "mNbMBBXeqH7rIEvMQmoVkgoq/h4JCwMKeRxwWG+lii0ArMINNmTzYMOtq16s" & ASCII.LF
     & "234UXDA4AL1cX1bdpU1m2CZ2DWEGx1c2osxLx2fydpfYeD5F+dchkKV75nbE" & ASCII.LF
     & "Q8+zUCOcQSvmCd/CmwYYGwoAAAAsBYJntksAIqEGXwAfC1K9qbP6zVZhEWzX" & ASCII.LF
     & "YLwpoO5FROAluozBvNnUDisCmwwAAAAA3g0gtwkC6ynk9Kj27A1Xs8mwncnQ" & ASCII.LF
     & "ey0VubkFyLaah7cnBfZGVPAyZ4A0SKaWEz/ruzw0O0e7+NSKTT+RD0uRIs57" & ASCII.LF
     & "OYYLIy2/ZhuHWP1WePoenBADRFFTu8jgMpxq1bSF/50P" & ASCII.LF
     & "-----END PGP PRIVATE KEY BLOCK-----";
   V6_Public : constant String :=
     "-----BEGIN PGP PUBLIC KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xioGZ7ZLABsAAAAgsurARqfz5VyBO1/r5xLQ/eAszKHz0sYjnv8qZOECFqLC" & ASCII.LF
     & "ogYfGwoAAAAzBYJntksAIqEGXwAfC1K9qbP6zVZhEWzXYLwpoO5FROAluozB" & ASCII.LF
     & "vNnUDisCmwMCHgkDJwkDAAAAADVxIFGWW5RfDcQfo78JEIu2NIL/f1Ievh++" & ASCII.LF
     & "IKN8LrVaEcSxT7AHZU+MUNtjtVbNb5Y5iIQu1S0Is4VuvifDvYrdM0KcYUiB" & ASCII.LF
     & "phv9MgZbXF9tH2Bg6kJ5WFUahV8Jej8VmU0iDc0WcmVhZGVyQGV4YW1wbGUu" & ASCII.LF
     & "aW52YWxpZMKYBhMbCgAAACkFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg" & ASCII.LF
     & "7kVE4CW6jMG82dQOKwAAAAB6myA3zq143iarvZ3ldM5md/xxwATqiz6R90P9" & ASCII.LF
     & "Cm3/GXS430azY5ZY94uNaYKZ43GD/mR3/LPQJ3xCbcmGLnry93xiQ7O8dkmm" & ASCII.LF
     & "L8qh0x50+QbhYpDbrB0ViUkGxtjcVGG5KgHOKgZntksAGQAAACAZOtMmjtoG" & ASCII.LF
     & "0yA0vgryFJjWzAQV3qh+6yBLzEJqFZIKKsKbBhgbCgAAACwFgme2SwAioQZf" & ASCII.LF
     & "AB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKbDAAAAADeDSC3CQLr" & ASCII.LF
     & "KeT0qPbsDVezybCdydB7LRW5uQXItpqHtycF9kZU8DJngDRIppYTP+u7PDQ7" & ASCII.LF
     & "R7v41IpNP5EPS5Eizns5hgsjLb9mG4dY/VZ4+h6cEANEUVO7yOAynGrVtIX/" & ASCII.LF
     & "nQ8=" & ASCII.LF
     & "-----END PGP PUBLIC KEY BLOCK-----";
   --  Independently sealed Node crypto packet with a fixed test salt.
   Expected_GCM : constant String :=
     "0sAEAgkDCioqKioqKioqKioqKioqKioqKioqKioqKioqKioqKioqW8z/5AkekpoH"
     & "kepgW5ZWnTKENJpE2CjmnvhfWdMG3Ql4mhrBdXvP889c6cpPG1cf9HJXTYflYijm"
     & "TC67YrZikKqLg5GvmjmeBqmwYs/6dBATiEKfzmthrExJFjC70/OvHP2XLZmex/sd"
     & "o690gZ8DinTnTyhww6P6rYwYt0m8IOKfj7M71BFEXvlrDglEEnyYUycvOs1O/+xl"
     & "xxJDeEcvkg==";
   --  Re-signed direct key fields for the same disposable key and independent
   --  libgcrypt EAX and OpenSSL OCB packet vectors using the GCM test salt.
   EAX_Direct : constant String :=
     "Bh8bCgAAADMFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKbAwIeCQMnCQ"
     & "EAAAAAG44gUZZblF8NxB+jvwkQi7Y0gv9/Uh6+H74go3wutVoRxLE8ZtN/iotxIbsdF+2Xl8kKNV9F"
     & "etYwl3+mXtsO7oMn57/l1JBDee5tqGBHlvy8k/rjI4okqzhx1iXfI+uicJML";
   Expected_EAX : constant String :=
     "0sAEAgkBCioqKioqKioqKioqKioqKioqKioqKioqKioqKioqKioqNdlc0uaT0lIUNHj2+b2xsgexMo"
     & "mHv02qfCYv2fXrrc4R6s25v104hiSZQdn9SZeGIDMvX52eyxHUcSF6vHcJvsD7gnO3rWigxSEUnkZc"
     & "dJoRssgRocAB9ZBDAeIbsOtBO5PDIggGF8LwoL0PvJPmP4ns9agPSgCl6ww7qH7ZPDnoDAzD0v96jg"
     & "SceQ4rtS/IMg0dN4Sd3Mv0h5rZoHmRHA==";
   OCB_Direct : constant String :=
     "Bh8bCgAAADMFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKbAwIeCQMnCQ"
     & "IAAAAAtOogUZZblF8NxB+jvwkQi7Y0gv9/Uh6+H74go3wutVoRxLHHm8JTrg3L25wYEfKuO7Lk6s09"
     & "B01I0L16VfpOwjGlSAeMxQ9Fqobkel0t2mOnO53ViDlR0OizkbLvDRbOgYIB";
   Expected_OCB : constant String :=
     "0sAEAgkCCioqKioqKioqKioqKioqKioqKioqKioqKioqKioqKioqD9HOdxf2BWXi28aGDuz4+Gbtbo"
     & "5IK8c46KE9khE0ISMYEjBkoOWOVNwGb913fapmGcNsPY9KV7sFprr4LrhVt2PsSdKmgee3UNtEIDuE"
     & "1uwYLaJDvgRSHs/O4l4DKIAZEoho8L2W1UjIw4Q3MZg31Wb1kQ0pBdl9Fx1DHqfDPfaoi7Y5IfXnCK"
     & "daotTKq5q3VgJ/evtZWTE6IAYht6OoPQ==";

   --  Independently signed v6 direct-key preferences for ZIP, ZLIB,
   --  BZip2 and ZIP with legacy session packets.
   Compression_Signatures : constant array (1 .. 4) of String (1 .. 216) :=
     ["Bh8bCgAAADMFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKbAwIW"
      & "AQMnCQMAAAAAnOkgUZZblF8NxB+jvwkQi7Y0gv9/Uh6+H74go3wutVoRxLEX+dGshLF1ji3v"
      & "pBitnSsD1y+pQs8KMTVl4M5yoaERXAbXz0d+Xmhiy646YbUZX7OkJsesH1MVF5Uu0JyV2rIH",
      "Bh8bCgAAADMFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKbAwIW"
      & "AgMnCQMAAAAATjEgUZZblF8NxB+jvwkQi7Y0gv9/Uh6+H74go3wutVoRxLG5oqpksw7Te8QV"
      & "YmCSsOig+OLE8eN5k0xtYwa62W7Erq71uc2xRaDDiLG2JdGi43HcyMumAbi5vAKCPRsXZ4wF",
      "Bh8bCgAAADMFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKbAwIW"
      & "AwMnCQMAAAAAmvAgUZZblF8NxB+jvwkQi7Y0gv9/Uh6+H74go3wutVoRxLFLDoJmGXDDawBp"
      & "y2I/nN4IjHF0uH9ioRxZDnpOFdf5gDcBlKP1qhXTYoUn4WiNNX2N2MjmY8OvbBO21NhEb/AP",
      "Bh8bCgAAADMFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKbAwIe"
      & "AQMWAQAAAAAAxU0gUZZblF8NxB+jvwkQi7Y0gv9/Uh6+H74go3wutVoRxLEDQT4ht3J7OrOO"
      & "6JtG8nAhlVvRyL+LLh8CUcnBh1mbGBAAFc5bC1+RUW0ek5bWU46v6fGEjKF5qADdfi1gWUIH"];

   function With_Direct_Signature (Signature : String) return String is
      Result : String := V6_Private;
      Pos : Positive := Ada.Strings.Fixed.Index (Result, "Bh8bCgAA");
   begin
      for C of Signature loop
         if Result (Pos) = ASCII.LF then
            Pos := Pos + 1;
         end if;
         Result (Pos) := C;
         Pos := Pos + 1;
      end loop;
      return Result;
   end With_Direct_Signature;

   --  Existing disposable keys reprotected with Node crypto AES-256-GCM.
   --  Argon2id (two passes, two lanes, 64 KiB) protects the primary.
   --  Iterated SHA-256 (v4) or SHA-512 (v6) protects the subkey.
   GCM_V4 : constant String :=
     "-----BEGIN PGP PRIVATE KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xYgEazVhKRYJKwYBBAHaRw8BAQdAR3WWj2ACzUO+G3vN5nWkjISKQ246yKE8" & ASCII.LF
     & "kytWSzLDLBH9CQMEoy2dLqM2AAenMPaH2148KgICBgIe66CBrd0VzljAsR71" & ASCII.LF
     & "sFABQhOH4zLMT/qKMEkhj6iTgbSuav7oKXM/61X+dRMKHHJOaWrYJ+ZS6vJ3" & ASCII.LF
     & "OVAqzSFPZmZsaW5lIDxmaXh0dXJlQGV4YW1wbGUuaW52YWxpZD7CwBMEExYK" & ASCII.LF
     & "AIUFgms1YSkDCwkHCRA/0x1kRpcxhkUUAAAAAAAcACBzYWx0QG5vdGF0aW9u" & ASCII.LF
     & "cy5vcGVucGdwanMub3JnFT+BozOMB3TNKCQ1j+whRqZFhMTzglKPtqggEEoc" & ASCII.LF
     & "w1kFFQoIDgwEFgACAQIZAQKbAwIeARYhBOxGmheOyrEy2XS3rD/THWRGlzGG" & ASCII.LF
     & "AACsTwD/bJANp6KbASZa2fY8G0Waxk6/8/kWp7qDD3/dNxDgv9EBAMDtBPZK" & ASCII.LF
     & "4FNFkqChivkVSqsqdbNwyc/tRJyVI+TKweIEx4QEazVhKRIKKwYBBAGXVQEF" & ASCII.LF
     & "AQEHQAfRdytgQOVNNUzsia+ynymufqJKxSvInnVNvrqvxkhuAwEIB/0JAwMI" & ASCII.LF
     & "LEznX+ZK6MQA/Ob/0EH+hgNr/fl9xyZzAFNSxIoXaUX8WC5JGoH8MVc2xXjD" & ASCII.LF
     & "6tFTn5ct9kxK+LAWOH7fsazUiqoIieLN2qbCvgQYFgoAcAWCazVhKQkQP9Md" & ASCII.LF
     & "ZEaXMYZFFAAAAAAAHAAgc2FsdEBub3RhdGlvbnMub3BlbnBncGpzLm9yZzp+" & ASCII.LF
     & "BVnPnC59sMD/hqwG/y8J8DGX+saO5erPmdX3y6zOApsMFiEE7EaaF47KsTLZ" & ASCII.LF
     & "dLesP9MdZEaXMYYAALFdAQD4yolVOjN5JW+dapF9zMrqurytahZADuOC+BYz" & ASCII.LF
     & "Cqn1dAEAoLtPXS32TbAsqcwzOPVjqq0equ9igTR9tl1H34RsSQ4=" & ASCII.LF
     & "-----END PGP PRIVATE KEY BLOCK-----";
   --  V6_Private reprotected independently with Node crypto, AES-128 primary and AES-192 subkey.
   Short_AES : constant String :=
     "-----BEGIN PGP PRIVATE KEY BLOCK-----" & ASCII.LF & ASCII.LF
     & "xX0GZ7ZLABsAAAAgsurARqfz5VyBO1/r5xLQ/eAszKHz0sYjnv8qZOECFqL+HgcLAwhB" & ASCII.LF
     & "DnGzxPsuzwDQ9Pd6gllrTpN5CT/eKqQIJPayiBNA7d3JBgPAzTplzL8T0wAlPgKXP1/q" & ASCII.LF
     & "SwSSV4omU/SUf1d/2w7QUAzs7Zvdyx3iMsKiBh8bCgAAADMFgme2SwAioQZfAB8LUr2p" & ASCII.LF
     & "s/rNVmERbNdgvCmg7kVE4CW6jMG82dQOKwKbAwIeCQMnCQMAAAAANXEgUZZblF8NxB+j" & ASCII.LF
     & "vwkQi7Y0gv9/Uh6+H74go3wutVoRxLFPsAdlT4xQ22O1Vs1vljmIhC7VLQizhW6+J8O9" & ASCII.LF
     & "it0zQpxhSIGmG/0yBltcX20fYGDqQnlYVRqFXwl6PxWZTSINzRZyZWFkZXJAZXhhbXBs" & ASCII.LF
     & "ZS5pbnZhbGlkwpgGExsKAAAAKQWCZ7ZLACKhBl8AHwtSvamz+s1WYRFs12C8KaDuRUTg" & ASCII.LF
     & "JbqMwbzZ1A4rAAAAAHqbIDfOrXjeJqu9neV0zmZ3/HHABOqLPpH3Q/0Kbf8ZdLjfRrNj" & ASCII.LF
     & "llj3i41pgpnjcYP+ZHf8s9AnfEJtyYYuevL3fGJDs7x2SaYvyqHTHnT5BuFikNusHRWJ" & ASCII.LF
     & "SQbG2NxUYbkqAcd9Bme2SwAZAAAAIBk60yaO2gbTIDS+CvIUmNbMBBXeqH7rIEvMQmoV" & ASCII.LF
     & "kgoq/h4ICwMKeRxwWG+lii0ArMINNmTzYMOtq16s234UXDa0CtvfXCs4OMqER829G5yW" & ASCII.LF
     & "5N48/+ayiKOtEqG3DEiRdkV5N58ysuOEoavvXJq1vLoq6B/CmwYYGwoAAAAsBYJntksA" & ASCII.LF
     & "IqEGXwAfC1K9qbP6zVZhEWzXYLwpoO5FROAluozBvNnUDisCmwwAAAAA3g0gtwkC6ynk" & ASCII.LF
     & "9Kj27A1Xs8mwncnQey0VubkFyLaah7cnBfZGVPAyZ4A0SKaWEz/ruzw0O0e7+NSKTT+R" & ASCII.LF
     & "D0uRIs57OYYLIy2/ZhuHWP1WePoenBADRFFTu8jgMpxq1bSF/50P" & ASCII.LF
     & "-----END PGP PRIVATE KEY BLOCK-----";
   GCM_V6 : constant String :=
     "-----BEGIN PGP PRIVATE KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xX8GZ7ZLABsAAAAgsurARqfz5VyBO1/r5xLQ/eAszKHz0sYjnv8qZOECFqL9" & ASCII.LF
     & "IwkDFAR4mOR4NIU4B0B4u0JyKeVfAgIGPGf+Wsq4DG7c/StTTOipHrywnEa2" & ASCII.LF
     & "DbxPC1jLK3YUETkx7JsHwf5Fkizn7WK7sBIlxqxId1jXGPRneGkzwpsGHxsK" & ASCII.LF
     & "AAAALAWCZ7ZLACKhBl8AHwtSvamz+s1WYRFs12C8KaDuRUTgJbqMwbzZ1A4r" & ASCII.LF
     & "ApsDAAAAALsAIEL/3vGqtDPVUlgszFnhvyb6A0H9tT5xRwO4OMzXUzdmL92Z" & ASCII.LF
     & "XG6/10DFHBHcRGL5G0sxlfqGAafi8eE+gRRG69PvmtFQ/jRKUqEV4og+Lb0X" & ASCII.LF
     & "Vh1H3vXyaRmrf/4v29SpCs0WcmVhZGVyQGV4YW1wbGUuaW52YWxpZMKYBhMb" & ASCII.LF
     & "CgAAACkFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE4CW6jMG82dQO" & ASCII.LF
     & "KwAAAAB6myA3zq143iarvZ3ldM5md/xxwATqiz6R90P9Cm3/GXS430azY5ZY" & ASCII.LF
     & "94uNaYKZ43GD/mR3/LPQJ3xCbcmGLnry93xiQ7O8dkmmL8qh0x50+QbhYpDb" & ASCII.LF
     & "rB0ViUkGxtjcVGG5KgHHdgZntksAGQAAACAZOtMmjtoG0yA0vgryFJjWzAQV" & ASCII.LF
     & "3qh+6yBLzEJqFZIKKv0aCQMLAwq1KjHdSRxRxQAfT5bsC4tpTg8og2mmpbU2" & ASCII.LF
     & "qK72th4HPf6avYbaQs8/WQZyAcgmU03Nm3uSnQskxRbEwGJ6Gi9lr1lOTmHC" & ASCII.LF
     & "mwYYGwoAAAAsBYJntksAIqEGXwAfC1K9qbP6zVZhEWzXYLwpoO5FROAluozB" & ASCII.LF
     & "vNnUDisCmwwAAAAA3g0gtwkC6ynk9Kj27A1Xs8mwncnQey0VubkFyLaah7cn" & ASCII.LF
     & "BfZGVPAyZ4A0SKaWEz/ruzw0O0e7+NSKTT+RD0uRIs57OYYLIy2/ZhuHWP1W" & ASCII.LF
     & "ePoenBADRFFTu8jgMpxq1bSF/50P" & ASCII.LF
     & "-----END PGP PRIVATE KEY BLOCK-----";
   --  Independent Node crypto RFC 9580 fixtures for V6_Public.
   --  Two complete 64-byte chunks, plus signed metadata ending in a short chunk.
   AEAD_Key : constant String :=
     Ch (193) & Ch (109) & Ch (6) & Ch (33) & Ch (6) & Ch (204) & Ch (52) & Ch (71) & Ch (179)
     & Ch (120) & Ch (79) & Ch (96) & Ch (98) & Ch (112) & Ch (125) & Ch (107) & Ch (19) & Ch (18)
     & Ch (191) & Ch (181) & Ch (13) & Ch (79) & Ch (59) & Ch (94) & Ch (131) & Ch (246) & Ch (110)
     & Ch (87) & Ch (253) & Ch (73) & Ch (43) & Ch (150) & Ch (153) & Ch (230) & Ch (3) & Ch (159)
     & Ch (5) & Ch (25) & Ch (93) & Ch (110) & Ch (149) & Ch (15) & Ch (103) & Ch (85) & Ch (236)
     & Ch (240) & Ch (225) & Ch (108) & Ch (212) & Ch (243) & Ch (166) & Ch (186) & Ch (31) & Ch (229)
     & Ch (151) & Ch (197) & Ch (36) & Ch (123) & Ch (84) & Ch (7) & Ch (145) & Ch (186) & Ch (95)
     & Ch (254) & Ch (114) & Ch (141) & Ch (238) & Ch (87) & Ch (31) & Ch (103) & Ch (40) & Ch (16)
     & Ch (7) & Ch (234) & Ch (9) & Ch (145) & Ch (210) & Ch (109) & Ch (59) & Ch (150) & Ch (73)
     & Ch (199) & Ch (123) & Ch (208) & Ch (69) & Ch (65) & Ch (164) & Ch (240) & Ch (151) & Ch (17)
     & Ch (164) & Ch (129) & Ch (44) & Ch (168) & Ch (175) & Ch (141) & Ch (199) & Ch (40) & Ch (231)
     & Ch (142) & Ch (176) & Ch (91) & Ch (176) & Ch (21) & Ch (83) & Ch (213) & Ch (103) & Ch (135)
     & Ch (101) & Ch (168) & Ch (106);
   AEAD_Block : constant String :=
     Ch (210) & Ch (192) & Ch (20) & Ch (2) & Ch (9) & Ch (3) & Ch (0) & Ch (16) & Ch (230)
     & Ch (11) & Ch (8) & Ch (239) & Ch (150) & Ch (250) & Ch (118) & Ch (65) & Ch (254) & Ch (240)
     & Ch (200) & Ch (25) & Ch (181) & Ch (145) & Ch (252) & Ch (134) & Ch (218) & Ch (175) & Ch (74)
     & Ch (153) & Ch (193) & Ch (28) & Ch (68) & Ch (228) & Ch (87) & Ch (9) & Ch (173) & Ch (86)
     & Ch (17) & Ch (75) & Ch (147) & Ch (99) & Ch (199) & Ch (46) & Ch (39) & Ch (135) & Ch (126)
     & Ch (8) & Ch (216) & Ch (177) & Ch (114) & Ch (43) & Ch (196) & Ch (109) & Ch (238) & Ch (167)
     & Ch (186) & Ch (7) & Ch (218) & Ch (36) & Ch (19) & Ch (36) & Ch (42) & Ch (16) & Ch (171)
     & Ch (248) & Ch (67) & Ch (24) & Ch (251) & Ch (174) & Ch (141) & Ch (12) & Ch (221) & Ch (122)
     & Ch (210) & Ch (45) & Ch (230) & Ch (128) & Ch (6) & Ch (223) & Ch (43) & Ch (154) & Ch (70)
     & Ch (145) & Ch (195) & Ch (91) & Ch (89) & Ch (188) & Ch (7) & Ch (199) & Ch (71) & Ch (143)
     & Ch (77) & Ch (178) & Ch (149) & Ch (234) & Ch (43) & Ch (206) & Ch (44) & Ch (199) & Ch (52)
     & Ch (117) & Ch (186) & Ch (107) & Ch (143) & Ch (142) & Ch (203) & Ch (71) & Ch (9) & Ch (251)
     & Ch (42) & Ch (144) & Ch (151) & Ch (207) & Ch (136) & Ch (114) & Ch (1) & Ch (170) & Ch (48)
     & Ch (214) & Ch (51) & Ch (230) & Ch (232) & Ch (9) & Ch (4) & Ch (146) & Ch (246) & Ch (109)
     & Ch (24) & Ch (119) & Ch (248) & Ch (122) & Ch (245) & Ch (54) & Ch (177) & Ch (239) & Ch (134)
     & Ch (168) & Ch (113) & Ch (237) & Ch (218) & Ch (23) & Ch (136) & Ch (227) & Ch (168) & Ch (68)
     & Ch (187) & Ch (158) & Ch (192) & Ch (230) & Ch (194) & Ch (187) & Ch (95) & Ch (118) & Ch (64)
     & Ch (31) & Ch (6) & Ch (252) & Ch (102) & Ch (18) & Ch (46) & Ch (25) & Ch (51) & Ch (94)
     & Ch (197) & Ch (49) & Ch (47) & Ch (212) & Ch (104) & Ch (65) & Ch (169) & Ch (0) & Ch (182)
     & Ch (10) & Ch (143) & Ch (79) & Ch (166) & Ch (113) & Ch (34) & Ch (240) & Ch (51) & Ch (47)
     & Ch (119) & Ch (154) & Ch (67) & Ch (148) & Ch (226) & Ch (221) & Ch (53) & Ch (244) & Ch (121)
     & Ch (140) & Ch (202) & Ch (243) & Ch (117) & Ch (132) & Ch (114) & Ch (61) & Ch (6) & Ch (214)
     & Ch (28) & Ch (70) & Ch (165) & Ch (149) & Ch (9) & Ch (49) & Ch (181) & Ch (99) & Ch (126)
     & Ch (252) & Ch (174) & Ch (35) & Ch (5) & Ch (154) & Ch (211) & Ch (220) & Ch (196);
   AEAD_Signed : constant String :=
     "-----BEGIN PGP MESSAGE-----" & ASCII.LF & ASCII.LF
     & "wW0GIQbMNEezeE9gYnB9axMSv7UNTzteg/ZuV/1JK5aZ5gOfBRldbpUPZ1Xs8OFs" & ASCII.LF
     & "1POmuh/ll8Uke1QHkbpf/nKN7lcfZygQB+oJkdJtO5ZJx3vQRUGk8JcRpIEsqK+N" & ASCII.LF
     & "xyjnjrBbsBVT1WeHZahq0sCtAgkDAAvktQC3QBFqwN2VSMeCWN7pLTSZQ8VAmFTM" & ASCII.LF
     & "gbulEZNHhNgLNRWdUXxhEOibNO2M9qLOssZVFicTsPr8UfAU1id29O+3z22TkXwH" & ASCII.LF
     & "tiJUnCRYfEW/52rzfDfP2pMLF0fKKaproyTOjdFuAiW9T28H545VHf4EswoFrlWM" & ASCII.LF
     & "nm1M7cO8j9qOUgfxnRXSSCg5TI1+pxGIYNlzJWtOD/pabk9+ru9Z+5sPE5mWtB13" & ASCII.LF
     & "SG5+S+BS1txuWN9OypeDtauBCUBkbvjLReUJpEkpnbnpiwIfxP8h0PrwTAgWjMZE" & ASCII.LF
     & "JET8sK1zCPbeTDYYor8VSJUfJqBw7AQUiCCDPntFQWRiHJ69zfrgh4RuVy8yPTKH" & ASCII.LF
     & "tApP8gxSNy68H09PzEueZDw8qMdKcQuCX/9fox9ereweRmZb1ozL6qzkkkHK51GD" & ASCII.LF
     & "M1bkaaz8ISEisXtX97UNNx7FncOFAzpyMGDqTHU4SwStmWTdqpLqdR549vfzRgs=" & ASCII.LF
     & "-----END PGP MESSAGE-----";
   --  OpenSSL OCB primary and libgcrypt EAX subkey, followed by two-chunk vectors.
   Mixed_Private : constant String :=
     "-----BEGIN PGP PRIVATE KEY BLOCK-----" & ASCII.LF
     & "" & ASCII.LF
     & "xXkGZ7ZLABsAAAAgsurARqfz5VyBO1/r5xLQ/eAszKHz0sYjnv8qZOECFqL9" & ASCII.LF
     & "HQkCCwMIFMCHaiFyO8wAaqSqIJhwrTXPJ4v0EygcIGstFZOsCkSdahqdSRCN" & ASCII.LF
     & "uj9rfsOaJzD5ptuXOkclKCuaLBidLeMpGrPa1+zRi/pIwqIGHxsKAAAAMwWC" & ASCII.LF
     & "Z7ZLACKhBl8AHwtSvamz+s1WYRFs12C8KaDuRUTgJbqMwbzZ1A4rApsDAh4J" & ASCII.LF
     & "AycJAwAAAAA1cSBRlluUXw3EH6O/CRCLtjSC/39SHr4fviCjfC61WhHEsU+w" & ASCII.LF
     & "B2VPjFDbY7VWzW+WOYiELtUtCLOFbr4nw72K3TNCnGFIgaYb/TIGW1xfbR9g" & ASCII.LF
     & "YOpCeVhVGoVfCXo/FZlNIg3NFnJlYWRlckBleGFtcGxlLmludmFsaWTCmAYT" & ASCII.LF
     & "GwoAAAApBYJntksAIqEGXwAfC1K9qbP6zVZhEWzXYLwpoO5FROAluozBvNnU" & ASCII.LF
     & "DisAAAAAepsgN86teN4mq72d5XTOZnf8ccAE6os+kfdD/Qpt/xl0uN9Gs2OW" & ASCII.LF
     & "WPeLjWmCmeNxg/5kd/yz0Cd8Qm3Jhi568vd8YkOzvHZJpi/KodMedPkG4WKQ" & ASCII.LF
     & "26wdFYlJBsbY3FRhuSoBx3oGZ7ZLABkAAAAgGTrTJo7aBtMgNL4K8hSY1swE" & ASCII.LF
     & "Fd6ofusgS8xCahWSCir9HgkBCwMIJxCFOY9HZaEAno10Xkvi7ujIizYZVJ46" & ASCII.LF
     & "pzfTU2lDg65qxZ32sjQQfmKkKU7bHnXQs8YFIoO5XZhB4wb8qZvEr/kKGk5u" & ASCII.LF
     & "Jxe+ecKbBhgbCgAAACwFgme2SwAioQZfAB8LUr2ps/rNVmERbNdgvCmg7kVE" & ASCII.LF
     & "4CW6jMG82dQOKwKbDAAAAADeDSC3CQLrKeT0qPbsDVezybCdydB7LRW5uQXI" & ASCII.LF
     & "tpqHtycF9kZU8DJngDRIppYTP+u7PDQ7R7v41IpNP5EPS5Eizns5hgsjLb9m" & ASCII.LF
     & "G4dY/VZ4+h6cEANEUVO7yOAynGrVtIX/nQ8=" & ASCII.LF
     & "-----END PGP PRIVATE KEY BLOCK-----";
   OCB_Block : constant String :=
     Ch (210) & Ch (192) & Ch (19) & Ch (2) & Ch (9) & Ch (2) & Ch (0) & Ch (248) & Ch (4) & Ch (68)
     & Ch (137) & Ch (87) & Ch (162) & Ch (65) & Ch (95) & Ch (137) & Ch (217) & Ch (41) & Ch (13)
     & Ch (110) & Ch (155) & Ch (253) & Ch (96) & Ch (65) & Ch (5) & Ch (111) & Ch (157) & Ch (96)
     & Ch (182) & Ch (15) & Ch (64) & Ch (89) & Ch (126) & Ch (64) & Ch (146) & Ch (97) & Ch (228)
     & Ch (25) & Ch (55) & Ch (193) & Ch (25) & Ch (105) & Ch (5) & Ch (163) & Ch (192) & Ch (165)
     & Ch (129) & Ch (146) & Ch (32) & Ch (77) & Ch (129) & Ch (250) & Ch (224) & Ch (154) & Ch (64)
     & Ch (247) & Ch (254) & Ch (103) & Ch (177) & Ch (53) & Ch (175) & Ch (139) & Ch (125) & Ch (37)
     & Ch (219) & Ch (232) & Ch (175) & Ch (179) & Ch (195) & Ch (145) & Ch (225) & Ch (102) & Ch (244)
     & Ch (215) & Ch (7) & Ch (58) & Ch (22) & Ch (248) & Ch (107) & Ch (49) & Ch (201) & Ch (6)
     & Ch (253) & Ch (72) & Ch (34) & Ch (100) & Ch (172) & Ch (121) & Ch (19) & Ch (205) & Ch (119)
     & Ch (245) & Ch (13) & Ch (154) & Ch (123) & Ch (43) & Ch (108) & Ch (136) & Ch (48) & Ch (139)
     & Ch (71) & Ch (179) & Ch (222) & Ch (123) & Ch (144) & Ch (37) & Ch (124) & Ch (255) & Ch (134)
     & Ch (210) & Ch (213) & Ch (8) & Ch (237) & Ch (219) & Ch (82) & Ch (69) & Ch (161) & Ch (235)
     & Ch (229) & Ch (171) & Ch (243) & Ch (148) & Ch (91) & Ch (193) & Ch (146) & Ch (246) & Ch (222)
     & Ch (65) & Ch (43) & Ch (189) & Ch (146) & Ch (65) & Ch (35) & Ch (95) & Ch (100) & Ch (79)
     & Ch (57) & Ch (123) & Ch (101) & Ch (100) & Ch (246) & Ch (0) & Ch (197) & Ch (174) & Ch (48)
     & Ch (61) & Ch (241) & Ch (163) & Ch (185) & Ch (74) & Ch (197) & Ch (239) & Ch (137) & Ch (24)
     & Ch (1) & Ch (52) & Ch (98) & Ch (41) & Ch (184) & Ch (204) & Ch (191) & Ch (57) & Ch (40)
     & Ch (195) & Ch (251) & Ch (155) & Ch (119) & Ch (240) & Ch (242) & Ch (114) & Ch (122) & Ch (132)
     & Ch (143) & Ch (40) & Ch (135) & Ch (68) & Ch (2) & Ch (71) & Ch (14) & Ch (75) & Ch (51)
     & Ch (33) & Ch (207) & Ch (14) & Ch (170) & Ch (71) & Ch (148) & Ch (81) & Ch (235) & Ch (72)
     & Ch (50) & Ch (119) & Ch (163) & Ch (176) & Ch (150) & Ch (225) & Ch (2) & Ch (187) & Ch (29)
     & Ch (211) & Ch (49) & Ch (63) & Ch (115) & Ch (11) & Ch (58) & Ch (5) & Ch (94) & Ch (37)
     & Ch (104) & Ch (227) & Ch (72) & Ch (185) & Ch (38) & Ch (78);
   EAX_Block : constant String :=
     Ch (210) & Ch (192) & Ch (19) & Ch (2) & Ch (9) & Ch (1) & Ch (0) & Ch (103) & Ch (169)
     & Ch (169) & Ch (220) & Ch (138) & Ch (60) & Ch (115) & Ch (93) & Ch (69) & Ch (54) & Ch (159)
     & Ch (251) & Ch (28) & Ch (33) & Ch (77) & Ch (16) & Ch (156) & Ch (97) & Ch (168) & Ch (2)
     & Ch (159) & Ch (82) & Ch (162) & Ch (173) & Ch (191) & Ch (70) & Ch (43) & Ch (23) & Ch (92)
     & Ch (62) & Ch (69) & Ch (10) & Ch (204) & Ch (91) & Ch (9) & Ch (241) & Ch (4) & Ch (158)
     & Ch (119) & Ch (30) & Ch (69) & Ch (233) & Ch (191) & Ch (57) & Ch (119) & Ch (13) & Ch (134)
     & Ch (86) & Ch (94) & Ch (97) & Ch (159) & Ch (0) & Ch (227) & Ch (91) & Ch (235) & Ch (246)
     & Ch (61) & Ch (224) & Ch (4) & Ch (1) & Ch (13) & Ch (206) & Ch (219) & Ch (118) & Ch (209)
     & Ch (93) & Ch (216) & Ch (68) & Ch (102) & Ch (122) & Ch (91) & Ch (238) & Ch (252) & Ch (229)
     & Ch (128) & Ch (241) & Ch (171) & Ch (133) & Ch (227) & Ch (36) & Ch (212) & Ch (153) & Ch (30)
     & Ch (199) & Ch (17) & Ch (135) & Ch (118) & Ch (237) & Ch (160) & Ch (218) & Ch (137) & Ch (43)
     & Ch (220) & Ch (180) & Ch (71) & Ch (138) & Ch (59) & Ch (201) & Ch (87) & Ch (213) & Ch (86)
     & Ch (137) & Ch (24) & Ch (39) & Ch (213) & Ch (152) & Ch (106) & Ch (45) & Ch (190) & Ch (70)
     & Ch (22) & Ch (99) & Ch (39) & Ch (183) & Ch (6) & Ch (189) & Ch (232) & Ch (2) & Ch (252)
     & Ch (224) & Ch (113) & Ch (85) & Ch (231) & Ch (88) & Ch (44) & Ch (133) & Ch (166) & Ch (139)
     & Ch (148) & Ch (97) & Ch (79) & Ch (113) & Ch (6) & Ch (5) & Ch (182) & Ch (41) & Ch (37)
     & Ch (226) & Ch (101) & Ch (200) & Ch (217) & Ch (44) & Ch (12) & Ch (131) & Ch (114) & Ch (38)
     & Ch (58) & Ch (164) & Ch (208) & Ch (48) & Ch (240) & Ch (166) & Ch (139) & Ch (119) & Ch (163)
     & Ch (177) & Ch (1) & Ch (91) & Ch (249) & Ch (55) & Ch (235) & Ch (182) & Ch (197) & Ch (231)
     & Ch (137) & Ch (112) & Ch (170) & Ch (217) & Ch (112) & Ch (99) & Ch (183) & Ch (79) & Ch (171)
     & Ch (38) & Ch (181) & Ch (123) & Ch (131) & Ch (62) & Ch (84) & Ch (240) & Ch (204) & Ch (253)
     & Ch (253) & Ch (134) & Ch (67) & Ch (28) & Ch (238) & Ch (226) & Ch (28) & Ch (189) & Ch (180)
     & Ch (16) & Ch (216) & Ch (113) & Ch (48) & Ch (15) & Ch (82) & Ch (141) & Ch (59) & Ch (21)
     & Ch (211) & Ch (208) & Ch (195) & Ch (64) & Ch (166) & Ch (137) & Ch (133);

   --  Independent AES-GCM fixtures for the AEAD_Key session. Each compressed
   --  stream has its own valid authentication tags, including negative cases.
   function Binary (Hex : String) return String is
      Result : String (1 .. Hex'Length / 2);
      Pos : Positive := Hex'First;
   begin
      for C of Result loop
         C := Character'Val (Integer'Value ("16#" & Hex (Pos .. Pos + 1) & "#"));
         Pos := Pos + 2;
      end loop;
      return Result;
   end Binary;

   Zip_Data : constant String := Binary
     ("d2c0090209030ae2b3d57172deeac1757c43503d52af08345dc10fd5c8f70c32068c83499d30b7eec3a305"
          & "24a71b8d6beb68a4dbc826af6060918e0312dd377d26fc9be33728362cca4f483e04bd75132e050b0b4189"
          & "64b524bd257c616b5dc7d6477f471ea4e3158a77fbbd5314e72a328244247a157a45cb1b5b54ea2ed65a24"
          & "de6642dd0abef91815270df3f0c8e697c76da7172aed86fd99617c5c282a551c23796c8d474c85ff73d4fe"
          & "32b53d7668867ac714ccf1c3d0beed72d94c7534d37c4ef92afdd4ce6e1630e1");
   Zlib_Data : constant String := Binary
     ("d2c00f0209030a34c141fb0089f9a1dbc96c9daf42205c8e375bc4cd9cd9be091559539ae7511abf8c2692"
          & "386db6e038590bfed1c3f97342517c0248a500d91a2b7a2b768b554e976c28ee6feb4cc48c977b4852c362"
          & "d21fc82fe6e7e0148a7cfa41e6ca3ffd48e0879b51c587530c31f4c8315b40015dd517894c8ea7541b1289"
          & "13ae4e6b1c34cf6d0c014df068bbb1906b21ef1322198c102ffc94212d4da78d0317d3c029ca8c88b37b4a"
          & "7dba3080cf5fd8a3139d9812dd4f65426010d78b84705be20a0b8115c065d8f2b3b1fbae1930");
   Bzip_Data : constant String := Binary
     ("d2780209030ad56226eccce9ad5ed1e8e562e92449ade19a01b00d9f9d3fdd60556c4a82455852393ccfaa"
          & "5a4050097d159c5c0842efc9d66fd11174b6fd2a3911d4c0ec660417e8539498ab84f585ea1ec2191e7e35"
          & "1d6670da4bfc6f2946727a3c830a825062fa89b1a714eb4388a932d1f8d4d2aca11f5166");
   Short_Zip : constant String := Binary
     ("d2c0080209030a6c3bb5ab89cec733b758c065ca1dd3c8cf0aae7d564217226c5c162473ae8f63071b197a"
          & "72beff284d431a972cba35a37c452cc78a02f16f624176e83f7b6720a92b1143bed5f606e0c63f8f8bc977"
          & "3171082ec6edee83dfdb405c09f0436d62bc383bd2530dd3ae686e15cd854c2d30f6be3bf3640bedea1f3a"
          & "b2495881023d8ac9ff0ebac5e3e7947539efec77cd752789925c2e55e44ca324ba65ce85de0bb831f3a2f3"
          & "8081daf902c9e353eb18abbfb55a5dfc13d9bd415f81a6b166b5e7d0789c05");
   Short_Zlib : constant String := Binary
     ("d2c00e0209030aeef881e69943e55f3c62f90b0f7f826b19f17926540bb6347a2503878e19ccd958d71f31"
          & "dd6999c78d4982a0d6ba0563b0726f23afa72e046489d1b7a3ac476382f47dda53c7fcfd434376fbb8c89c"
          & "04aef18dc8f65ff144fab356f9fae308e40ae0730e91ca39155e97ca9d909091bb3b6a036f2b64038e09af"
          & "713d40a744cc4676b81f8b53d343d9a783f5d93eccca6afadbcaf29b71f5c92a8e361e2fe57ba816f2a849"
          & "544addab9d07837eb6c614704fa2e1ee451fd7a4b3d944885ae80d2db8d848e92c55e7b1ba");
   Short_Bzip : constant String := Binary
     ("d2770209030af0ae680031199ca118a099a88377fb370e8f7564fba43b0c6065561eb45270500b30fadf99"
          & "f26a331fc3a135572938e0a9a90b2752d68b9447c366c8bf996d699912fa8e219224223ee1de28f4082eb2"
          & "f60180f4af91bd59d4283aa26c7d406e4458e14c5a37be7c1671575c5ab0a913216231");
   Trailing : constant String := Binary
     ("d2c00a0209030a9628ee8a7138ff45212e219d575ca6d319b2cc24d631aa83e9e109b0b510fd8a8cbcb06c"
          & "367b9e44e6a1267b323c16fc6a06d8db7fca7e0f92c643770d0438608b5634c0a376e36b674240d47d5dcb"
          & "eaf4c53f265d64347ffe7e5d304521db1246bc38d3e386c9628f103a7f78718d6a938c53b1085a78fd091f"
          & "353c60d0c9a0fc667d7bf15635b67e3a919fad9e70de256a97a85a02029cbaa7814ac2a4ac84ad3e3c2d0f"
          & "3c40083ab30da9e6e2634d96553fe1e906daab2ed0fd733e636dd848958d588d75");
   Nested : constant String := Binary
     ("d2c00f0209030a2e6e4fe7df43b778d089495e2af1baed2b8a37fd813486df0da29c08b9dee0ae71fdc8af"
          & "a7fb2cf028e95fd0d6de40f1bda046ab51faa0eee3a9f488e5d4ae32f6068804c2f5505e1be9735dccbc13"
          & "8932102bb772d634a46ab299af83466d6ea53d0a5edca04a25d3599d574f76212f5d781c011ae89093bd6c"
          & "1a1faacfc6d17d05fd958f220785514aff253f639c7ced586a5f6cfa7ae252af0173fa048adf11fffac301"
          & "b06577e7173edc6c5d75d3ec44f6acb64707231f51804925d2bb102a446654df39ddb472b583");
   Compressed_Token : constant String :=
     "-----BEGIN PGP MESSAGE-----" & ASCII.LF & ASCII.LF
     & "wW0GIQbMNEezeE9gYnB9axMSv7UNTzteg/ZuV/1JK5aZ5gOfBRldbpUPZ1Xs8OFs1POmuh/ll8Uke1QHkbpf/n" & ASCII.LF
     & "KN7lcfZygQB+oJkdJtO5ZJx3vQRUGk8JcRpIEsqK+NxyjnjrBbsBVT1WeHZahq0lQCCQMKYMYthEE6AX2TTEe3" & ASCII.LF
     & "aNcG9rx78KEjKhbIWNvp8bpkmGFxlTZKy7dx3UPWKahILb4Xp26Vhswbbvhn/H/Wti8EMacNTbkHGVIROy6fDo" & ASCII.LF
     & "ZRa58=" & ASCII.LF
     & "-----END PGP MESSAGE-----";
   Oversized_Token : constant String :=
     "-----BEGIN PGP MESSAGE-----" & ASCII.LF & ASCII.LF
     & "wW0GIQbMNEezeE9gYnB9axMSv7UNTzteg/ZuV/1JK5aZ5gOfBRldbpUPZ1Xs8OFs1POmuh/ll8Uke1QHkbpf/n" & ASCII.LF
     & "KN7lcfZygQB+oJkdJtO5ZJx3vQRUGk8JcRpIEsqK+NxyjnjrBbsBVT1WeHZahq0nACCQMKnZQFEL+3iqxwwTgH" & ASCII.LF
     & "oUYXOn/50i/t0Gl+qVyDFoqythknH+BGG8SYv3+Ts2irmicNoCAZCvUoHEgzjpcu53TIdEmhkpUPjC36iaEyS3" & ASCII.LF
     & "nsBo2KWEDTRmNRgsArRjK43IsgNMb4X3GzWkFgXDez" & ASCII.LF
     & "-----END PGP MESSAGE-----";

   --  Independent GCM packet with partial lengths on the SEIPD, raw DEFLATE
   --  packet and literal packet. The literal ends with a zero-length fragment.
   Streamed_Block : constant String := Binary
     ("d2e90209030ab0079cbd72e71fcd9005547814bda7b11766f4e5b8dbf533f1f57344c0362d8dd14998fc17ac"
          & "101528d0d143604cf9a7d0b8181c1404c8c023e877ce21bf63b699a8d6fd1e3a27e1057f37dab1a6ea28cc51"
          & "1f590dffd5e76a8bdb62135627edd91b25af0944412ecad77cd0b9a1ec75b2a4ac3adc719e70ed38450383d7"
          & "2797723b6a77ca62a2ecab01a915b58cb9b0a7d0f7d9591d13f1ba02271d76d1ba06e8149e2ed45919205f5a"
          & "de3b07c76fb56c33e85a7c8331168a53cba531de9b63b5594d3942a7dd7758737cdbe78bff131f495edefd13"
          & "bfd6cf2f724e02122e99c51e6473e8ca1b56429f092dad6b0739466528292d859eb5cfeb8d0fb598d0e2ad22"
          & "81e3a56186811980088c994287999e8d347b4940ce6335f82007f8782b3527c366d3a8d4c6963c4962fe9fd5"
          & "02b3be9f278940545d0c01ebe9ab327b61072b0d408c94740e04704f310512e62fd871e26b350a666dbaf0c6"
          & "651a4bf0bf4651494f7b73d724495ad79e298fda233d2144cfc090606c5dd7a7f9d962ab29a57efbb03b4232"
          & "2f909b53962b3e2e38fd2a10e42d6f81ae60320dd911a627dde69001ba67d1e71120144465ac318852212b28"
          & "d643a2efb1bc366edfe4b7c0a7b90f1bd4dc8fb281390bab770f089eeb04c715524d95debba5f3d15502e71f"
          & "3f4dd91352dc4c4387352fbef1a389254b93858cb16ecef1cacd12f8f5785676cc5f88f82ecb938f50b798ca"
          & "485c88a813764c886033eaef1337087e87ab0d273292cb5459ed0530c6739422ce8fc5d406bef5491c1fea9c"
          & "de19f8ee7d30bbf49b5a2ab014a79a9857c64e532f5ded50c55cf4d44d");
   Duplicate_Padding : constant String := Binary
     ("d2c0080209030ac8c222f9ee9f1a044e62ca7b1590e24659205b43d1306cb1240d22af7c4d5f9822fa75c301"
          & "6bc6d80072ccf6ba769505e781bd2804f5238d74f166647012f92f0945c5f5bda7fed23b9b41901948e87ccc"
          & "becefdd2254895e73baf5f4528d5ec0c9840127c63110827a0c8b368fe8755c95b8e2984cf25f3ac77ea5785"
          & "9d3f47c8748546d1e11d21e48720742a6971e177d0566ac6e448be4b3a581d68c916c86ddbdc12bcc4fc484b"
          & "959ebc0133e70d7db5644786d099cea83b829f7414a6646ee65606");
   Truncated_Padding : constant String := Binary
     ("d2c0070209030aa6645e6544ab00ede4d983936a609197c15f4a562b0031098733e4f0adf95bb1c311010b2a"
          & "79bc3a3f6fd79d89140f630e946ebce4c32d955ca453d6fde51ba751e02cac949bfdd472bb1b709565600d8e"
          & "562f8011fba90a88b478364be2df1c783d91163b49331e5c10a9c5b44c6d74a1c59fbf918cd509fdb68b37a0"
          & "63c9126dd8a847baab6fa91b2a8b9b11269a511acda86fee14e1ec0e09deb5d568731cd7f203742cd5ec9586"
          & "fb4b51c95f6fb5d6e71a4c557236249ec592bead64c7bfb21009");

   type Lookup_Scenario is
     (Current_Key, Disabled_Key, Unverified_Only, Duplicate_Key, Missing_List, Wrong_Flags, Wrong_Primary,
      Bad_Signature, Invalid_List);
   List_Data, List_Signature : Unbounded_String;
   procedure Prepare_List (Signer : Proton_Drive.OpenPGP.Key; Data : String) is
   begin
      List_Data := To_Unbounded_String (Data);
      List_Signature := To_Unbounded_String (Proton_Drive.OpenPGP.Writer.Sign_Key_List (Signer, Data));
   end Prepare_List;
   Lookup_Mode : Lookup_Scenario := Current_Key;
   Bare_Primary : constant String :=
     "-----BEGIN PGP PUBLIC KEY BLOCK-----" & ASCII.LF & ASCII.LF
     & "xjMEazVhKRYJKwYBBAHaRw8BAQdAR3WWj2ACzUO+G3vN5nWkjISKQ246yKE8kytWSzLDLBE=" & ASCII.LF
     & "-----END PGP PUBLIC KEY BLOCK-----";
   type Scenario is (Listing, Good, Bad_Manifest, Bad_Block, Bad_Renewal, Bad_URL,
                     Writing, Mismatch, Bad_Readback, Trashing, Wrong_Link,
                     Lost_Block_ACK, Bad_Prefix, Lost_Commit_ACK, Already_Committed, Resume_Draft, Large_Archive);
   Revising, Conflict, Stale : Boolean := False;
   Revision_Drafts : Natural := 0;
   Large_Block_Seen : Boolean := False;
   Trash_Calls : Natural := 0;
   Mode : Scenario := Listing;
   Parallel_Test, Pair_Test, Reject_Pair, Sparse_Test, Empty_Test : Boolean := False;
   Storage_Calls : Natural := 0;
   Published, Created_Share : Unbounded_String;
   Link_Writes : Natural := 0;
   Corrupt_Confirmation : Boolean := False;
   Access_Role : Character := '4';
   Removed, Revoked, Declined : Boolean := False;
   Uploaded : array (1 .. 2) of Unbounded_String;
   Uploaded_Count, Commits, Reads : Natural := 0;
   type Readback_Renewal is
     (No_Renewal, Renew_Read, Changed_Hash, Changed_State, Changed_Revision, Changed_Index, Foreign_URL, Reject_Again);
   Renewal : Readback_Renewal := No_Renewal;
   Renewals, Renewed_Reads : Natural := 0;
   Drafts, Sends, Revisions : Natural := 0;
   Sent_Packet, Sent_Manifest : Unbounded_String;
   First_Block_Fields, Valid_Block_Fields, Swapped_Block_Fields : Unbounded_String;

   function Raw_Block_Hash (Data : Unbounded_String) return String is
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
      return Result;
   end Raw_Block_Hash;

   function Block_Hash (Data : Unbounded_String) return String is
     (Http_Client.Auth.Base64_Encode (Raw_Block_Hash (Data)));
   procedure Visit (Name : String; Folder : Boolean) is
   begin
      pragma Assert (Name = "offline-folder-hash-key" and then Folder);
      Listed := Listed + 1;
   end Visit;
   type Verification_Flow is
     (Captcha_Only, Captcha_Code, Captcha_Success, Invalid_Token, Invalid_Challenge, SMS_Code, Email_Code, Complete);
   Raw_Challenge : Unbounded_String;
   Challenge_Count : Natural := 0;
   Flow : Verification_Flow := Captcha_Only;
   type Factor_Case is (TOTP, Foreign_RP, Wrong_ID, Wrong_Hash, No_Touch, No_Verification, Hardware);
   Factor : Factor_Case := TOTP;
   Methods : aliased Accounts.Login_Methods;
   Touches : Natural := 0;
   Client_Data : constant String :=
     "{""type"":""webauthn.get"",""challenge"":""AAECAwQFBgcICQoLDA0ODw"","
     & """origin"":""https://account.proton.me"",""crossOrigin"":false}";
   Code_Sent : Boolean := False;
   function Secret (Label : String) return String is
     (if Label = "Proton password" then "abc123"
      elsif Label = "Send a Proton verification code to email address" then "test@example.com"
      elsif Label = "Send a Proton verification code to phone number with country prefix" then "+4512345678"
      elsif Flow = Invalid_Token then "private token"
      elsif Flow = Invalid_Challenge then raise Program_Error with "Unexpected secret prompt"
      else "123456");

   function Escaped (Value : String := Modulus) return String is
      Text : Unbounded_String;
   begin
      for C of Value loop
         if C = ASCII.LF then
            Append (Text, "\n");
         elsif C in '"' | '\' then
            Append (Text, '\');
            Append (Text, C);
         else
            Append (Text, C);
         end if;
      end loop;
      return To_String (Text);
   end Escaped;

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
        & ",""SignatureEmail"":"""
        & (if History = Other_Signer then "b@example.com" else To_String (Revision_Author)) & """,";
      Doc : Jsonlib.Documents.Document;
      Error : Jsonlib.Errors.Error_Info;
      function Field (Name : String) return String is (Doc.As_String (Doc.Member (Doc.Root, Name)));
   begin
      if Pair_Test and then Operation = Accounts.Send_Block then
         Response := Null_Unbounded_String;
         Diagnostic := Null_Unbounded_String;
         if Session.Access_Token = "first" then
            if Reject_Pair then
               return Proton_Drive.SDK_HTTP_Failed;
            end if;
            Uploaded (1) := To_Unbounded_String (Payload);
         else
            pragma Assert (Session.Access_Token = "second");
            Uploaded (2) := To_Unbounded_String (Payload);
         end if;
         return Proton_Drive.SDK_Ok;
      end if;
      if Parallel_Test and then Operation = Accounts.Storage and then Payload = "two" then
         Response := Null_Unbounded_String;
         Diagnostic := Null_Unbounded_String;
         if Mode = Bad_Block then
            Response := To_Unbounded_String (Cipher_0);
            return Proton_Drive.SDK_Ok;
         end if;
         return Proton_Drive.SDK_Provider_Missing;
      end if;
      if Operation = Accounts.Challenge and then Flow /= Complete then
         Response := Null_Unbounded_String;
         Diagnostic := Null_Unbounded_String;
         Challenge_Count := Challenge_Count + 1;
         pragma Assert (Challenge_Count <= 2);
         if Flow = Invalid_Challenge then
            Response := Raw_Challenge;
            return Proton_Drive.SDK_HTTP_Failed;
         elsif Flow in Captcha_Code | Captcha_Success | Invalid_Token then
            if Length (Session.Verification_Token) = 0 then
               Response := To_Unbounded_String
                 ("{""Code"":9001,""Details"":{""HumanVerificationMethods"":[""captcha"""
                  & (if Flow = Captcha_Success then ",""email""" else "")
                  & "],""WebUrl"":""https://verify.proton.me/test""}}");
               return Proton_Drive.SDK_HTTP_Failed;
            elsif Flow = Captcha_Success then
               pragma Assert (Session.Verification_Method = "captcha" and then Session.Verification_Token = "123456");
               Flow := Complete;
            else
               pragma Assert (Session.Verification_Method = "captcha" and then Session.Verification_Token = "123456");
               Response := To_Unbounded_String ("{""Code"":9001}");
               Flow := SMS_Code;
               return Proton_Drive.SDK_HTTP_Failed;
            end if;
         elsif not Code_Sent then
            pragma Assert (Length (Session.Verification_Token) = 0);
            Response := To_Unbounded_String
              ("{""Code"":9001,""Details"":{""HumanVerificationMethods"":[""captcha"""
               & (case Flow is when SMS_Code => ",""sms""", when Email_Code => ",""email""", when others => "")
               & "]}}");
            return Proton_Drive.SDK_HTTP_Failed;
         elsif Flow = SMS_Code then
            pragma Assert (Session.Verification_Method = "sms"
                           and then Session.Verification_Token = "+4512345678:123456");
            Response := To_Unbounded_String ("{""Code"":9001}");
            return Proton_Drive.SDK_HTTP_Failed;
         else
            pragma Assert (Session.Verification_Method = "email"
                           and then Session.Verification_Token = "test@example.com:123456");
            Flow := Complete;
         end if;
      elsif Operation /= Accounts.Request_Code then
         pragma Assert (Length (Session.Verification_Token) = 0 and then Length (Session.Verification_Method) = 0);
      end if;
      if Operation /= Accounts.Request_Code then
         Calls := Calls + 1;
      end if;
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
         when Accounts.Latest_Event =>
            pragma Assert (Resource = "v/events/latest");
            Response := To_Unbounded_String ("{""Code"":1000,""EventID"":""a1""}");
         when Accounts.Volume_Events =>
            pragma Assert (Resource in "v/events/a1" | "v/events/b2" | "v/events/c3" | "v/events/loop");
            if Resource = "v/events/a1" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""EventID"":""b2"",""Events"":[],""More"":false,""Refresh"":true}");
            elsif Resource = "v/events/b2" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""EventID"":""c3"",""Events"":[{""EventType"":2,""Link"":{""LinkID"":""abc"","
                  & """ParentLinkID"":""folder""}}],""More"":true,""Refresh"":false}");
            elsif Resource = "v/events/loop" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""EventID"":""loop"",""Events"":[],""More"":true,""Refresh"":false}");
            else
               Response := To_Unbounded_String
                 ("{""Code"":1000,""EventID"":""d4"",""Events"":[{""EventType"":1,""Link"":{""LinkID"":""new"","
                  & """ParentLinkID"":""folder""}}],""More"":false,""Refresh"":false}");
            end if;
         when Accounts.Trash_Page =>
            pragma Assert (Resource = "v/trash?pageSize=500&page=0");
            Response := To_Unbounded_String
              ("{""Code"":1000,""Trash"":[{""ShareID"":""other"",""LinkIDs"":[""elsewhere""]},"
               & "{""ShareID"":""s"",""LinkIDs"":[""abc""]}]}");
         when Accounts.Rename_Link =>
            pragma Assert (Resource in "v/links/abc/rename" | "v/links/folder/rename"
                           and then Index (Payload, "renamed.zip") = 0);
            pragma Assert (Index (Payload, """OriginalHash""") > 0);
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Trash_Link | Accounts.Restore_Link | Accounts.Move_Link | Accounts.Delete_Link =>
            if Operation = Accounts.Move_Link then
               pragma Assert (Resource = "v/links/move-multiple" and then Index (Payload, "renamed.zip") = 0);
               pragma Assert (Index (Payload, """NodePassphraseSignature""") > 0);
            else
               pragma Assert (Resource = (if Operation = Accounts.Trash_Link then "v/trash_multiple"
                              elsif Operation = Accounts.Delete_Link then "v/trash/delete_multiple"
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
            pragma Assert (not Foreign_Share or else Field ("SignatureAddress") = "recipient@example.com");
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
            if Pair_Test then
               if Sparse_Test then
                  pragma Assert (Index (Payload, """Index"":1,") /= 0);
                  Response := To_Unbounded_String
                    ("{""Code"":1000,""UploadLinks"":[{""Index"":1,"
                     & """BareURL"":""https://storage.proton.me/new"",""Token"":""first""}]}");
                  return Proton_Drive.SDK_Ok;
               end if;
               Uploaded_Count := Uploaded_Count + 1;
               Response := To_Unbounded_String
                 ("{""Code"":1000,""UploadLinks"":[{""Index"":" & Uploaded_Count'Image
                  & ",""BareURL"":""https://storage.proton.me/new"",""Token"":"""
                  & (if Uploaded_Count = 1 then "first" else "second") & """}]}");
               return Proton_Drive.SDK_Ok;
            end if;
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
            Sparse_Test := False;
            pragma Assert (not Foreign_Share or else Field ("SignatureAddress") = "recipient@example.com");
            pragma Assert (Resource = Revision_Path and then Uploaded_Count = (if Empty_Test then 0 else 2));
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
            if Sparse_Test then
               pragma Assert (Resource = "https://storage.proton.me/2");
               Response := Uploaded (2);
               return Proton_Drive.SDK_Ok;
            end if;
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
            if Sparse_Test then
               if Resource = Revision_Path & "?PageSize=100&FromBlockIndex=1" then
                  Response := To_Unbounded_String
                    ("{""Code"":1000,""Revision"":{""ID"":""rev"",""State"":0,""Blocks"":[{""Index"":2,""Hash"":"""
                     & Block_Hash (Uploaded (2))
                     & """,""Token"":""read-token"",""BareURL"":""https://storage.proton.me/2""}]}}");
               else
                  pragma Assert (Resource = Revision_Path & "?PageSize=100&FromBlockIndex=3");
                  Response := To_Unbounded_String
                    ("{""Code"":1000,""Revision"":{""ID"":""rev"",""State"":0,""Blocks"":[]}}");
               end if;
            elsif Empty_Test then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Revision"":{""ID"":""rev"",""State"":1,""ManifestSignature"":"""
                  & Escaped (To_String (Sent_Manifest)) & """,""Blocks"":[]}}");
            elsif Resource = "v/files/abc/revisions" then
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
                  & Escaped (if Mode = Bad_Manifest then Content_Signature
                             elsif Length (Contributor_Manifest) > 0 then To_String (Contributor_Manifest)
                             else Manifest_Signature)
                  & """,""Blocks"":[{""Index"":1,""Hash"":""" & Hash_0 & ""","
                  & To_String (First_Block_Fields) & """Token"":""one"",""BareURL"":"""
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
         when Accounts.Shares =>
            Response := To_Unbounded_String
              ("{""Code"":1000,""Shares"":[{""ShareID"":""share1"",""VolumeID"":""v""}]}");
         when Accounts.Create_Share =>
            pragma Assert (Resource = "v/shares");
            Jsonlib.Parsers.Parse (Payload, Doc, Error);
            pragma Assert (Field ("RootLinkID") = "abc" and then Field ("AddressID") = "a");
            pragma Assert (Field ("PassphraseKeyPacket") /= Field ("NameKeyPacket"));
            declare
               package PGP renames Proton_Drive.OpenPGP;
               Owner, Share : PGP.Key;
               Secret : Unbounded_String;
            begin
               pragma Assert (PGP.Unlock (Key_Armor, SRP.Key_Password ("fixture-password", "MDEyMzQ1Njc4OWFiY2RlZg=="),
                                          Owner));
               pragma Assert (PGP.Open_Token (Owner, Field ("SharePassphrase"), Secret));
               pragma Assert (PGP.Verify (Owner, To_String (Secret), Field ("SharePassphraseSignature")));
               pragma Assert (PGP.Unlock (Field ("ShareKey"), To_String (Secret), Share));
               PGP.Clear (Owner);
               PGP.Clear (Share);
            end;
            Created_Share := To_Unbounded_String
              ("{""Code"":1000,""ShareID"":""created"",""VolumeID"":""v"",""LinkID"":""abc"",""AddressID"":""a"","
               & """Creator"":""fixture@example.invalid"",""Key"":""" & Escaped (Field ("ShareKey")) & """}");
            Response := To_Unbounded_String ("{""Code"":1000,""Share"":{""ID"":""created""}}");
         when Accounts.External_Invitation =>
            pragma Assert (Resource = "share1/external-invitations");
            Jsonlib.Parsers.Parse (Payload, Doc, Error);
            declare
               Row : constant Jsonlib.Documents.Node := Doc.Member (Doc.Root, "ExternalInvitation");
               function Value (Name : String) return String is (Doc.As_String (Doc.Member (Row, Name)));
            begin
               pragma Assert (Value ("InviterAddressID") = "a" and then Value ("InviteeEmail") = "guest@example.org");
               Response := To_Unbounded_String
                 ("{""Code"":1000,""ExternalInvitation"":{""ExternalInvitationID"":""ext"","
                  & """InviteeEmail"":""guest@example.org"",""Permissions"":6,""ExternalInvitationSignature"":"""
                  & Value ("ExternalInvitationSignature") & """}}");
            end;
         when Accounts.Link_Modulus =>
            Response := To_Unbounded_String
              ("{""Code"":1000,""ModulusID"":""mod1"",""Modulus"":""" & Escaped & """}");
         when Accounts.Create_Link | Accounts.Update_Link =>
            Jsonlib.Parsers.Parse (Payload, Doc, Error);
            pragma Assert (Resource =
                           (if Operation = Accounts.Create_Link then "share1/urls" else "share1/urls/link1"));
            pragma Assert (Index (Payload, "private-link-password") = 0);
            pragma Assert (Field ("SRPVerifier")'Length = 344 and then Field ("SRPModulusID") = "mod1");
            pragma Assert (Field ("SharePassphraseKeyPacket")'Length = 64);
            Link_Writes := Link_Writes + 1;
            Published := To_Unbounded_String
              ("{""Code"":1000,""ShareURLs"":[{""ShareID"":""share1"",""ShareURLID"":""link1"","
               & """PublicUrl"":""https://drive.proton.me/urls/abc"","
               & (if Operation = Accounts.Update_Link then """CreatorEmail"":""fixture@example.invalid""," else "")
               & Payload (Payload'First + 1 .. Payload'Last) & "]}");
            Response := To_Unbounded_String ("{""Code"":1000,""ShareURL"":{""ShareURLID"":""link1""}}");
         when Accounts.Public_Links =>
            pragma Assert (Resource = "share1/urls");
            if Length (Published) > 0 then
               Response := Published;
               if Corrupt_Confirmation and then Link_Writes = 4 then
                  Replace_Element (Response, Index (Response, "fixture@example.invalid"), 'x');
               end if;
               return Proton_Drive.SDK_Ok;
            end if;
            Response := To_Unbounded_String
              ("{""Code"":1000,""ShareURLs"":["
               & (if Revoked then "" else "{""ShareID"":""share1"",""ShareURLID"":""link1"",""Permissions"":4,"
                  & """CreatorEmail"":""fixture@example.invalid"",""Password"":""hidden""}") & "]}");
         when Accounts.Remove_Public_Link =>
            pragma Assert (Resource = "share1/urls/link1" and then Payload = "");
            Revoked := True;
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Create_Invitation =>
            pragma Assert (Resource = "share1/invitations" and then Length (Sent_Invite) = 0);
            Jsonlib.Parsers.Parse (Payload, Doc, Error);
            pragma Assert (not Jsonlib.Errors.Failed (Error));
            declare
               Row : constant Jsonlib.Documents.Node := Doc.Member (Doc.Root, "Invitation");
               function Value (Name : String) return String is (Doc.As_String (Doc.Member (Row, Name)));
            begin
               pragma Assert (Value ("InviterEmail") = "fixture@example.invalid"
                              and then Value ("InviteeEmail") = "recipient@example.com"
                              and then Natural (Doc.As_Integer (Doc.Member (Row, "Permissions"))) = 4);
               Invite_Packet := To_Unbounded_String (Value ("KeyPacket"));
               Invite_Signature := To_Unbounded_String (Value ("KeyPacketSignature"));
               Sent_Invite := To_Unbounded_String
                 ("{""Code"":1000,""Invitation"":{""InvitationID"":""incoming"",""ShareID"":""share1"","
                  & """InviterEmail"":""fixture@example.invalid"",""InviteeEmail"":""recipient@example.com"","
                  & """Permissions"":4,"
                  & """KeyPacket"":""" & To_String (Invite_Packet) & """,""KeyPacketSignature"":"""
                  & To_String (Invite_Signature) & """}}");
               Response := Sent_Invite;
            end;
         when Accounts.Invitation_Details =>
            pragma Assert (Resource = "/incoming" and then Payload = "");
            Response := Sent_Invite;
         when Accounts.Join_Share =>
            pragma Assert (Resource = "/incoming/accept" and then not Joined);
            Jsonlib.Parsers.Parse (Payload, Doc, Error);
            pragma Assert (not Jsonlib.Errors.Failed (Error) and then Field ("SessionKeySignature")'Length > 120
                           and then Field ("SessionKeySignature") /= Invite_Signature);
            Joined := True;
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Inbox_Page =>
            if Length (Sent_Invite) /= 0 then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Invitations"":["
                  & (if Joined then "" else "{""ShareID"":""share1"",""InvitationID"":""incoming"","
                       & """ShareTargetType"":1}") & "],""More"":false}");
            elsif Resource = "?ShareTargetTypes%5B%5D=1&ShareTargetTypes%5B%5D=2" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Invitations"":[{""ShareID"":""s1"",""InvitationID"":""one"","
                  & """ShareTargetType"":1}],""More"":1,""AnchorID"":""next""}");
            else
               pragma Assert (Resource = "?ShareTargetTypes%5B%5D=1&ShareTargetTypes%5B%5D=2&AnchorID=next");
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Invitations"":["
                  & (if Declined then "" else "{""ShareID"":""s2"",""InvitationID"":""two"",""ShareTargetType"":2}")
                  & "],""More"":false}");
            end if;
         when Accounts.Reject_Invitation =>
            pragma Assert (Resource = "/two/reject" and then Payload = "");
            Declined := True;
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Access_List =>
            if Resource = "share1/members" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Members"":["
                  & (if Removed then "" else "{""MemberID"":""recipient"",""Email"":""fixture@example.invalid"","
                       & """Permissions"":" & Access_Role & "}") & "]}");
            elsif Resource = "share1/invitations" then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Invitations"":[{""InvitationID"":""pending"",""InviteeEmail"":""b@example.com"","
                  & """Permissions"":4}]}");
            else
               pragma Assert (Resource = "share1/external-invitations");
               Response := To_Unbounded_String
                 ("{""Code"":1000,""ExternalInvitations"":[{""ExternalInvitationID"":""outside"","
                  & """InviteeEmail"":""c@example.com"",""Permissions"":6}]}");
            end if;
         when Accounts.Access_Edit =>
            pragma Assert (Payload in "{""Permissions"":6}" | "{""Permissions"":4}");
            if Resource = "share1/members/recipient" then
               Access_Role := Payload (Payload'Last - 1);
            else
               pragma Assert (Resource = "share1/external-invitations/outside");
            end if;
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Access_Remove =>
            pragma Assert (Resource = "share1/members/recipient" and then Payload = "");
            Removed := True;
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Access_Resend =>
            pragma Assert (Resource = "share1/invitations/pending/sendemail" and then Payload = "");
            Response := To_Unbounded_String ("{""Code"":1000}");
         when Accounts.Share_Details =>
            if Resource = "created" then
               Response := Created_Share;
               return Proton_Drive.SDK_Ok;
            end if;
            Response := To_Unbounded_String
              ("{""Code"":1000,"
               & (if Resource = "fileShare" then """ShareID"":""fileShare"",""LinkID"":""abc"",""LinkType"":2,"
                  else """ShareID"":""share1"",""LinkID"":""l"",""LinkType"":1,")
               & """VolumeID"":""v"",""AddressID"":""a"",""Creator"":""fixture@example.invalid"","
               & """Key"":""" & Escaped (Child_Armor)
               & """,""Passphrase"":""" & Escaped (if Foreign_Share then To_String (Recipient_Token) else Token_Armor)
               & """,""PassphraseSignature"":"""
               & Escaped (if Length (Rotated_Signature) = 0 then Sig_Armor else To_String (Rotated_Signature))
               & """}");
         when Accounts.Links =>
            if Payload = "{""LinkIDs"":[""l""]}" and then not Folder_Cycle then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Links"":[{""Link"":{""LinkID"":""l"","
                  & """SignatureEmail"":""fixture@example.invalid"","
                  & """NodeKey"":""" & Escaped (Child_Armor) & """,""NodePassphrase"":""" & Escaped (Token_Armor)
                  & """,""NodePassphraseSignature"":""" & Escaped (Sig_Armor) & """},"
                  & """Folder"":{""NodeHashKey"":""" & Escaped (Hash_Armor) & """}}]}");
               return Proton_Drive.SDK_Ok;
            elsif Building_Path then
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
               & """SignatureEmail"":""fixture@example.invalid"",""NameSignatureEmail"":""fixture@example.invalid"","
               & """Name"":""" & Escaped (Hash_Armor) & """,""NameHash"":"""
               & (if Corrupt then "bad" else "0f8c2e67639a786ceffd01c7f8040ba86defb2d45acf5ef2c00d385eb1a14b17")
               & """,""NodeKey"":""" & Escaped (Child_Armor) & """,""NodePassphrase"":""" & Escaped (Token_Armor)
               & """,""NodePassphraseSignature"":""" & Escaped (Sig_Armor) & """},"
               & """Folder"":{""NodeHashKey"":""" & Escaped (Hash_Armor) & """},""File"":{"
               & """ActiveRevision"":{""RevisionID"":"""
               & (if Stale then "other" elsif Revising and then Mode = Already_Committed then "rev" else "r")
               & """,""SignatureEmail"":""" & To_String (Revision_Author) & """},"
               & """ContentKeyPacket"":""" & Content_Packet & """,""ContentKeyPacketSignature"":"""
               & Escaped (Content_Signature) & """}}]}");
         when Accounts.Epoch_Proof =>
            pragma Assert (Resource = "42/proof?Identifier=fixture%40example.invalid&Revision=1");
            Response := To_Unbounded_String ("{""Code"":1000,""Proof"":{""Type"":1,""Verifier"":""invalid""}}");
         when Accounts.Public_Keys =>
            pragma Assert (Payload = "" and then Session.Access_Token = Expected_Access);
            pragma Assert (Resource in "fixture%40example.invalid" | "x%2Btest%26other%40example.invalid"
                             | "recipient%40example.com" | "skl-test%40hawking.proton.black"
                             | "modern%40example.invalid");
            declare
               Mixed : constant Boolean := Resource = "skl-test%40hawking.proton.black";
               Key : constant String :=
                 (if Mixed then Mixed_Legacy
                  elsif Resource = "modern%40example.invalid" then Modern_Public
                  elsif Resource = "recipient%40example.com" then To_String (Recipient_Keys.Public_Key)
                  else Creator_Public);
               Row : constant String :=
                 ("{""Flags"":" & (if Lookup_Mode = Disabled_Key then "1" elsif Lookup_Mode = Wrong_Flags then "7"
                                   else "3") & ",""Primary"":" & (if Lookup_Mode = Wrong_Primary then "0" else "1")
                  & ",""PublicKey"":""" & Escaped (Key) & """}");
               Signed : constant String :=
                 (if Lookup_Mode = Missing_List then ""
                  else ",""SignedKeyList"":{""Revision"":1,""MinEpochID"":1,""Data"":"""
                    & Escaped (To_String (List_Data))
                    & """,""Signature"":"""
                    & Escaped (if Lookup_Mode = Bad_Signature then Sig_Armor else To_String (List_Signature)) & """}");
            begin
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Address"":{""Keys"":["
                  & (if Mixed then "{""Flags"":3,""Primary"":1,""PublicKey"":""" & Escaped (To_String (Companion))
                     & """}," else "")
                  & (case Lookup_Mode is
                        when Unverified_Only => "",
                        when Duplicate_Key => Row & "," & Row,
                        when Invalid_List => "{}",
                        when others => Row)
                  & "]" & Signed & "},""Unverified"":{""Keys"":[" & Row & "]},""CatchAll"":{""Keys"":[" & Row & "]}}");
            end;
         when Accounts.Request_Code =>
            pragma Assert (not Code_Sent and then Length (Session.UID) = 0 and then Length (Session.Access_Token) = 0);
            pragma Assert (Payload =
                             (if Flow = Email_Code then
                                 "{""Type"":""email"",""Destination"":{""Address"":""test@example.com""}}"
                              else "{""Type"":""sms"",""Destination"":{""Phone"":""+4512345678""}}"));
            Code_Sent := True;
            Response := To_Unbounded_String ("{""Code"":1000}");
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
               & (if Factor /= TOTP then """2FA"":{""Enabled"":" & (if Factor = Hardware then "3" else "2")
                  & ",""FIDO2"":{""AuthenticationOptions"":{"
                  & """publicKey"":{""rpId"":""" & (if Factor = Foreign_RP then "example.org" else "proton.me")
                  & """,""challenge"":[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15],""userVerification"":""required"","
                  & """allowCredentials"":[{""id"":[1]},{""id"":[0,255]}]}}}}}"
                  else """2FA"":{""Enabled"":1}}"));
         when Accounts.Two_Factor =>
            pragma Assert (Calls = 3);
            if Factor = TOTP then
               pragma Assert (Payload = "{""TwoFactorCode"":""123456""}");
            else
               pragma Assert (Factor = Hardware and then Touches = 1);
               Jsonlib.Parsers.Parse (Payload, Doc, Error);
               pragma Assert (not Jsonlib.Errors.Failed (Error));
               declare
                  F : constant Jsonlib.Documents.Node := Doc.Member (Doc.Root, "FIDO2");
                  IDs : constant Jsonlib.Documents.Node := Doc.Member (F, "CredentialID");
                  function Value (Name : String) return String is (Doc.As_String (Doc.Member (F, Name)));
               begin
                  pragma Assert (Doc.Has_Member (F, "AuthenticationOptions") and then Doc.Length (IDs) = 2);
                  pragma Assert (Natural (Doc.As_Integer (Doc.Element (IDs, 1))) = 0
                                 and then Natural (Doc.As_Integer (Doc.Element (IDs, 2))) = 255);
                  pragma Assert (Value ("ClientData") = Http_Client.Auth.Base64_Encode (Client_Data));
                  pragma Assert (Value ("AuthenticatorData") = "olnCtQ14UID4vn8XyvgVbI0Y9H7br1GPpvWfKc0o8VwFAAAAAQ==");
                  pragma Assert (Value ("Signature") = Http_Client.Auth.Base64_Encode ("fixture signature"));
               end;
            end if;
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
               & """CreatorEmail"":""fixture@example.invalid"",""Key"":""" & Escaped (Child_Armor)
               & """,""Passphrase"":""" & Escaped
                 (if Rotated_Upload and then Length (Recipient_Token) > 0 then To_String (Recipient_Token)
                  else Token_Armor)
               & """,""PassphraseSignature"":"""
               & Escaped (Sig_Armor) & """},""Link"":{""Link"":{""LinkID"":""l"","
                  & """SignatureEmail"":""fixture@example.invalid"","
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
               & """Keys"":["
               & (if Historical_User then "{""Primary"":1,""ID"":""recent""},{""Primary"":0,""Active"":"
                    & (if Inactive then "0," else "1,") else "{""Primary"":1,")
               & """ID"":""k"",""PrivateKey"":"""
               & Escaped (Key_Armor) & """}]}}");
         when Accounts.Key_Salts =>
            Response := To_Unbounded_String
              ("{""Code"":1000,""KeySalts"":[{""ID"":""k"",""KeySalt"":""MDEyMzQ1Njc4OWFiY2RlZg==""}]}");
         when Accounts.Address_Keys =>
            if Foreign_Share or else Rotated_Upload then
               Response := To_Unbounded_String
                 ("{""Code"":1000,""Addresses"":[{""ID"":""a"",""Email"":"""
                  & (if Foreign_Share then "recipient@example.com" else "fixture@example.invalid") & """,""Keys"":["
                  & "{""Primary"":1,""PrivateKey"":""" & Escaped (To_String (Recipient_Keys.Private_Key))
                  & """,""Token"":""" & Escaped (To_String (Recipient_Keys.Token))
                  & """,""Signature"":""" & Escaped (To_String (Recipient_Keys.Token_Signature)) & """}"
                  & To_String (Extra_Address) & "]}]}");
               return Proton_Drive.SDK_Ok;
            end if;
            Response := To_Unbounded_String
              ("{""Code"":1000,""Addresses"":[{""ID"":""a"",""Email"":""fixture@example.invalid"",""Keys"":["
               & (if Historical then "{""Primary"":1},{""Primary"":0,""Active"":" & (if Inactive then "0," else "1,")
                  else "{""Primary"":1,")
               & """PrivateKey"":""" & Escaped (Child_Armor) & """,""Token"":""" & Escaped (Token_Armor)
               & """,""Signature"":""" & Escaped (Sig_Armor) & """}" & To_String (Extra_Address) & "]}]}");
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
   procedure Device (RP, Client : String; Credential, Data, Signature : out Unbounded_String) is
      Flags : constant Character := Ch (case Factor is when No_Touch => 4, when No_Verification => 1, when others => 5);
   begin
      Touches := Touches + 1;
      pragma Assert (RP = "proton.me" and then Client = Client_Data and then Factor not in TOTP | Foreign_RP);
      Credential := To_Unbounded_String (Ch (0) & Ch (if Factor = Wrong_ID then 254 else 255));
      Data := To_Unbounded_String (Raw_Block_Hash (To_Unbounded_String (if Factor = Wrong_Hash then "other" else RP))
                                   & Flags & Ch (0) & Ch (0) & Ch (0) & Ch (1));
      Signature := To_Unbounded_String ("fixture signature");
   end Device;
   package Mock is new Accounts.Protocol (Exchange, Concurrent_Storage => True, Authenticator => Device'Access);
   Item : Accounts.Account;
   Diagnostic : Unbounded_String;
   procedure Check_Trees is
      package Trees renames Backup.Proton_Trees;
      use type Accounts.Drive_Action;
      Folder_Name : Unbounded_String := To_Unbounded_String ("sub");
      Folder_ID : Unbounded_String := To_Unbounded_String ("folder");
      package Files renames Project_Tools.Files;
      Base : constant String := Hostkit.Fs.Create_Temporary_Directory ("backup-tree-");
      Root : constant String := Base & "/local";
      State : constant String := Base & "/state";
      Session : constant String := Base & "/session";
      Local_File : constant String := Root & "/sub/file.txt";
      Remote_Data, Version : Unbounded_String;
      Totals : Trees.Summary;
      Sent, Received : Natural := 0;
      Unsafe, Offline, Interrupted : Boolean := False;
      Policy : Trees.Options;
      Cache : aliased Trees.Watch_Cache;
      Listings, Scoped, Shallow : Natural := 0;
      Changed, Parent_Visible, Batch_Events, Move_Event, Fail_Subtree : Boolean := False;
      Remote_Name : Unbounded_String := To_Unbounded_String ("sub/file.txt");
      Owner : Unbounded_String := To_Unbounded_String (String'(1 .. 64 => 'a'));
      Tree_Folder : Unbounded_String := To_Unbounded_String (String'(1 .. 64 => 'b'));
      Interrupted_Publish : Boolean := False;
      Extra_Name : Unbounded_String;
      Incoming : Unbounded_String;
      Renamed : constant String := Root & "/sub/new.txt";
      function Drive
        (Session_Path, Remote_Path, Local : String; Action : Accounts.Drive_Action;
         Diagnostic : out Unbounded_String;
         Resume : Boolean := False; Revision_ID : String := ""; Require_Missing : Boolean := False;
         Report : access Accounts.Transfer_Report := null; Source : Accounts.Archive_State := Accounts.No_Archive;
         Observe : access procedure (Name, Version : String) := null;
         Progress : access procedure (Bytes : Ada.Directories.File_Size; Blocks, Count : Natural) := null;
         Tree : access Accounts.Tree_Identity := null)
         return Proton_Drive.SDK_Status
      is
         use type Accounts.Archive_State;
      begin
         Diagnostic := Null_Unbounded_String;
         pragma Assert (Session_Path = Session);
         pragma Assert (Tree /= null and then Tree.Depth = 1);
         if (Length (Tree.Owner) > 0 and then Tree.Owner /= Owner)
           or else (Length (Tree.Folder) > 0 and then Tree.Folder /= Tree_Folder)
         then
            Diagnostic := To_Unbounded_String ("Changed sync identity");
            return Proton_Drive.SDK_Invalid_Config;
         end if;
         Tree.Owner := Owner;
         Tree.Folder := Tree_Folder;
         pragma Assert (Resume = ((Policy.Queue_Offline or else Policy.Resume) and then Observe = null
                                  and then Action in Accounts.Read_Only | Accounts.Sync_File));
         if Progress /= null then
            Progress (1024, 1, 1);
            pragma Assert (Ada.Strings.Fixed.Index (Trees.Last_Status (State), "KiB/s") > 0);
         end if;
         if Interrupted and then Resume then
            return Proton_Drive.SDK_Offline;
         end if;
         if Action = Accounts.Watch_Events then
            Report.Event_ID := To_Unbounded_String ("a1");
            Report.Volume_ID := To_Unbounded_String ("v");
            Report.Changed := Local /= "" and then Changed;
            if Move_Event then
               Report.Changes.Append
                 (Accounts.Drive_Event'(To_Unbounded_String ("dest"), To_Unbounded_String ("abc"), False));
            elsif Batch_Events then
               for ID of String'("ab") loop
                  Report.Changes.Append
                    (Accounts.Drive_Event'(To_Unbounded_String ("folder"), To_Unbounded_String (ID & "bc"), ID = 'b'));
               end loop;
            end if;
            return Proton_Drive.SDK_Ok;
         elsif Observe /= null and then Remote_Path = "tree/dest" then
            Scoped := Scoped + 1;
            if Fail_Subtree then
               Observe ("uncommitted", "r/abc");
            end if;
            return Proton_Drive.SDK_Ok;
         elsif Observe /= null and then Remote_Path = "tree/sub" then
            Scoped := Scoped + 1;
            if Fail_Subtree then
               return Proton_Drive.SDK_Offline;
            end if;
            if Remote_Name = "sub/file.txt" then
               Observe ("file.txt", To_String (Version) & "/abc");
            end if;
            return Proton_Drive.SDK_Ok;
         elsif Observe /= null then
            if Action = Accounts.List_Children then
               Shallow := Shallow + 1;
            else
               Listings := Listings + 1;
            end if;
            pragma Assert (Remote_Path = "tree");
            if Offline then
               return Proton_Drive.SDK_Offline;
            end if;
            if Parent_Visible then
               Observe ("dest", "/dest");
            end if;
            if Length (Extra_Name) > 0 then
               Observe (To_String (Extra_Name), "extra/other");
            end if;
            if Length (Folder_ID) > 0 then
               Observe (To_String (Folder_Name), "/" & To_String (Folder_ID));
            end if;
            if Unsafe then
               Observe ("../escape", "bad");
            elsif Length (Version) > 0 then
               Observe (To_String (Remote_Name), To_String (Version) & "/abc");
            end if;
            return Proton_Drive.SDK_Ok;
         end if;
         if Action = Accounts.Make_Path then
            pragma Assert (Remote_Path = "tree/sub" and then Length (Folder_ID) = 0);
            Folder_ID := To_Unbounded_String ("created");
            return Proton_Drive.SDK_Ok;
         elsif Action = Accounts.Move_Folder then
            pragma Assert (Remote_Path = "tree/sub" and then Revision_ID = "folder" and then Local = "tree/dest/moved");
            Folder_Name := To_Unbounded_String ("dest/moved");
            Remote_Name := To_Unbounded_String ("dest/moved/file.txt");
            return Proton_Drive.SDK_Ok;
         elsif Action = Accounts.Trash_Empty_Folder then
            pragma Assert (Remote_Path = "tree/sub" and then Revision_ID = "folder");
            Report.Link_ID := Folder_ID;
            Folder_ID := Null_Unbounded_String;
            return Proton_Drive.SDK_Ok;
         end if;
         pragma Assert (Remote_Path = "tree/" & To_String (Remote_Name) and then Revision_ID = Version);
         case Action is
            when Accounts.Move_File =>
               pragma Assert (Local = "tree/sub/new.txt");
               Remote_Name := To_Unbounded_String ("sub/new.txt");
               return Proton_Drive.SDK_Ok;
            when Accounts.Trash_File =>
               Report.Link_ID := To_Unbounded_String ("abc");
               Version := Null_Unbounded_String;
               return Proton_Drive.SDK_Ok;
            when Accounts.Sync_File =>
               pragma Assert (Require_Missing = (Length (Version) = 0));
               pragma Assert (Source = Accounts.Inspect_Archive (Local));
               Sent := Sent + 1;
               Remote_Data := To_Unbounded_String (Files.Read_Raw_File (Local));
               Version := To_Unbounded_String (if Sent = 1 then "one" else "two");
            when Accounts.Read_Only =>
               Received := Received + 1;
               pragma Assert (Hostkit.Fs.Entry_Is_Absent (Local));
               Files.Write_Raw_File (Local, To_String (Remote_Data));
               if Interrupted_Publish then
                  Incoming := To_Unbounded_String (Local);
                  return Proton_Drive.SDK_HTTP_Failed;
               end if;
            when Accounts.Verify_File =>
               return (if Files.Read_Raw_File (Local) = Remote_Data then Proton_Drive.SDK_Ok
                       else Proton_Drive.SDK_Content_Mismatch);
            when others => raise Program_Error;
         end case;
         Report.Revision_ID := Version;
         return Proton_Drive.SDK_Ok;
      end Drive;
      function Run (Preview : Boolean := False; Watch : Boolean := False) return Boolean is
        (Trees.Run (Session, "tree", Root, State, True, Preview, Totals, Diagnostic, Drive'Access, Policy,
                    (if Watch then Cache'Access else null)));
   begin
      pragma Assert (Base /= "");
      Ada.Directories.Create_Directory (Root);
      Ada.Directories.Create_Directory (Root & "/sub");
      Ada.Directories.Create_Directory (State);
      pragma Assert (Backup.Platform.Set_Permissions (State, 8#700#));
      Files.Write_Raw_File (Session, "fixture");
      pragma Assert (Trees.Pause (State, True) and then Trees.Is_Paused (State));
      pragma Assert (not Run and then Listings = 0);
      pragma Assert (Trees.Pause (State, False) and then not Trees.Is_Paused (State));
      if Hostkit.Fs.Create_Hard_Link (Session, Root & "/secret") then
         pragma Assert (not Run and then Sent = 0);
         Ada.Directories.Delete_File (Root & "/secret");
      end if;
      Policy.Watch_Seconds := 1;
      Ada.Environment_Variables.Set ("BACKUP_PROTON_WATCH_LIMIT", "65537");
      pragma Assert (not Run and then Listings = 0);
      Ada.Environment_Variables.Clear ("BACKUP_PROTON_WATCH_LIMIT");
      Policy.Watch_Seconds := 0;
      if Backup.Platform.Create_Symlink (Session, Local_File) then
         pragma Assert (not Run (True));
         Policy.Skip_Special := True;
         Policy.Detect_Renames := True;
         pragma Assert (not Run (True));
         Policy.Detect_Renames := False;
         Version := To_Unbounded_String ("skip");
         pragma Assert (Run (True) and then Sent = 0 and then Received = 0 and then Totals.Conflicts = 0);
         Policy.Propagate_Deletes := True;
         pragma Assert (not Run (True));
         Policy := (others => <>);
         Version := Null_Unbounded_String;
         Listings := 0;
         Ada.Directories.Delete_File (Local_File);
      end if;
      Files.Write_Raw_File (Local_File, "outdated");
      Policy.Queue_Offline := True;
      Offline := True;
      pragma Assert (not Run (True) and then not Totals.Deferred);
      pragma Assert (not Run and then Totals.Deferred and then Sent = 0);
      pragma Assert (Ada.Strings.Fixed.Index (Trees.Last_Status (State), "Queued") > 0);
      Offline := False;
      Files.Write_Raw_File (Local_File, "original");
      Policy.Ignore_File := To_Unbounded_String (Base & "/rules");
      pragma Assert (not Run and then Sent = 0);
      Files.Write_Raw_File (Base & "/rules", "sub/" & ASCII.LF);
      pragma Assert (Run (True) and then Totals.Uploaded = 0 and then Totals.Downloaded = 0);
      Files.Write_Raw_File (Base & "/rules", "*.txt" & ASCII.LF & "!sub/file.txt" & ASCII.LF);
      Files.Write_Raw_File (Base & "/secret-key", "fixture listing password");
      pragma Assert (Backup.Platform.Set_Permissions (Base & "/secret-key", 8#600#));
      Ada.Environment_Variables.Set ("BACKUP_PROTON_SESSION_KEY_FILE", Base & "/secret-key");
      declare
         Sealed : constant String := Accounts.Queue_Listing ("tree", "private/file.txt", Opening => False);
         Bad : String := Sealed;
      begin
         pragma Assert (Sealed /= "" and then Ada.Strings.Fixed.Index (Sealed, "private/file.txt") = 0);
         pragma Assert (Accounts.Queue_Listing ("tree", Sealed, Opening => True) = "private/file.txt");
         pragma Assert (Accounts.Queue_Listing ("other", Sealed, Opening => True) = "");
         Bad (Bad'Last) := (if Bad (Bad'Last) = 'a' then 'b' else 'a');
         pragma Assert (Accounts.Queue_Listing ("tree", Bad, Opening => True) = "");
      end;
      Interrupted := True;
      pragma Assert (not Run and then Totals.Deferred and then Sent = 0);
      Changed := True;
      Listings := 0;
      pragma Assert (not Run and then Totals.Deferred and then Listings = 1 and then Sent = 0);
      Changed := False;
      Interrupted := False;
      pragma Assert (Run (True) and then Sent = 0 and then Totals.Uploaded = 1, To_String (Diagnostic));
      Listings := 0;
      pragma Assert (Run and then Sent = 1 and then Remote_Data = "original", To_String (Diagnostic));
      pragma Assert (Listings = 0 and then Totals.Reused_Directories = 2 and then Totals.Reused_Digests = 0);
      Ada.Environment_Variables.Clear ("BACKUP_PROTON_SESSION_KEY_FILE");
      pragma Assert (Ada.Strings.Fixed.Index (Trees.Last_Status (State), "Synced") > 0);
      pragma Assert (Run and then Totals.Unchanged = 1 and then Sent = 1);
      Owner := To_Unbounded_String (String'(1 .. 64 => 'c'));
      Policy.Propagate_Deletes := True;
      pragma Assert (not Run and then Sent = 1 and then Received = 0);
      Owner := To_Unbounded_String (String'(1 .. 64 => 'a'));
      Tree_Folder := To_Unbounded_String (String'(1 .. 64 => 'd'));
      pragma Assert (not Run and then Sent = 1 and then Received = 0);
      Tree_Folder := To_Unbounded_String (String'(1 .. 64 => 'b'));
      Policy.Propagate_Deletes := False;
      Listings := 0;
      Ada.Directories.Create_Directory (Root & "/dest");
      Parent_Visible := True;
      pragma Assert (Run (Watch => True) and then Listings = 1);
      pragma Assert (Run (Watch => True) and then Listings = 1 and then Totals.Unchanged = 1);
      pragma Assert (Totals.Reused_Directories = 3 and then Totals.Reused_Digests = 1);
      --  An unchanged directory does not guarantee unchanged file contents.
      Ada.Directories.Rename (Local_File, Base & "/prior");
      Files.Write_Raw_File (Local_File, "original");
      pragma Assert (Run (Watch => True) and then Totals.Unchanged = 1 and then Totals.Reused_Digests = 0);
      Files.Write_Raw_File (Base & "/rules", "*.tmp" & ASCII.LF);
      pragma Assert (Run (Watch => True) and then Totals.Reused_Directories = 0 and then Totals.Reused_Digests = 0);
      Files.Write_Raw_File (Base & "/rules", "*.txt" & ASCII.LF & "!sub/file.txt" & ASCII.LF);
      pragma Assert (Run (Watch => True) and then Totals.Reused_Directories = 0);
      Changed := True;
      Batch_Events := True;
      pragma Assert (Run (Watch => True) and then Scoped = 1 and then Listings = 1 and then Totals.Unchanged = 1);
      Batch_Events := False;
      Move_Event := True;
      pragma Assert (Run (Watch => True) and then Scoped = 3 and then Listings = 1);
      Fail_Subtree := True;
      pragma Assert (Run (Watch => True) and then Scoped = 5 and then Listings = 2 and then Totals.Unchanged = 1);
      Fail_Subtree := False;
      Move_Event := False;
      Parent_Visible := False;
      Ada.Directories.Delete_Directory (Root & "/dest");
      pragma Assert (Run (Watch => True) and then Listings = 3);
      Changed := False;
      Files.Write_Raw_File (Local_File, "local edit");
      Files.Write_Raw_File (Base & "/rules", "*.txt");
      Policy.Propagate_Deletes := True;
      pragma Assert (Run and then Sent = 1 and then Totals.Removed = 0 and then Totals.Downloaded = 0);
      Policy.Propagate_Deletes := False;
      Policy.Ignore_File := Null_Unbounded_String;
      pragma Assert (Run (Watch => True) and then Sent = 2 and then Remote_Data = "local edit");
      --  Even without a cursor change the uploaded file must be reobserved.
      declare
         Before : constant Natural := Listings;
         Partial : constant Natural := Scoped;
      begin
         pragma Assert (Run (Watch => True) and then Totals.Unchanged = 1 and then Sent = 2);
         pragma Assert (Listings = Before and then Scoped = Partial + 1);
      end;
      Version := To_Unbounded_String ("three");
      Interrupted := True;
      pragma Assert (not Run and then Totals.Deferred and then Received = 0);
      Interrupted := False;
      Remote_Data := To_Unbounded_String ("remote edit");
      pragma Assert (Run and then Received = 1 and then Files.Read_Raw_File (Local_File) = Remote_Data);
      Version := To_Unbounded_String ("four");
      Remote_Data := To_Unbounded_String ("another edit");
      Files.Write_Raw_File (Local_File, "conflict");
      pragma Assert (not Run and then Totals.Conflicts = 1 and then Sent = 2 and then Received = 1);
      pragma Assert (Files.Read_Raw_File (Local_File) = "conflict" and then Remote_Data = "another edit");
      Policy.Resolve := Trees.Keep_Both;
      declare
         Saved : constant String := Local_File & ".proton-conflict-" &
           Http_Client.Crypto.Digest_File_SHA256_Hex (Local_File) (1 .. 12);
      begin
         pragma Assert (Run (True) and then not Ada.Directories.Exists (Saved));
         Files.Write_Raw_File (Saved, "existing");
         pragma Assert (not Run and then Totals.Conflicts = 1 and then Files.Read_Raw_File (Saved) = "existing");
         Ada.Directories.Delete_File (Saved);
         pragma Assert (Run and then Received = 2 and then Files.Read_Raw_File (Local_File) = Remote_Data);
         pragma Assert (Files.Read_Raw_File (Saved) = "conflict");
         Ada.Directories.Delete_File (Saved);
      end;
      Policy.Resolve := Trees.Prefer_Local;
      Version := To_Unbounded_String ("five");
      Files.Write_Raw_File (Local_File, "winner");
      pragma Assert (Run and then Sent = 3 and then Remote_Data = "winner");
      Policy.Detect_Renames := True;
      pragma Assert (Run and then Totals.Unchanged = 1);
      Ada.Directories.Create_Directory (Root & "/dest");
      Parent_Visible := True;
      Ada.Directories.Rename (Root & "/sub", Root & "/dest/moved");
      pragma Assert (Run (True) and then Totals.Renamed = 1 and then Folder_Name = "sub", To_String (Diagnostic));
      pragma Assert (Run and then Totals.Renamed = 1 and then Folder_Name = "dest/moved", To_String (Diagnostic));
      Folder_Name := To_Unbounded_String ("sub");
      Remote_Name := To_Unbounded_String ("sub/file.txt");
      pragma Assert (Run and then Totals.Renamed = 1 and then Ada.Directories.Exists (Local_File),
                     To_String (Diagnostic));
      pragma Assert (Run and then Totals.Unchanged = 1);
      Ada.Directories.Rename (Local_File, Renamed);
      pragma Assert (Run (True) and then Totals.Renamed = 1 and then Remote_Name = "sub/file.txt");
      pragma Assert (Run and then Totals.Renamed = 1 and then Remote_Name = "sub/new.txt", To_String (Diagnostic));
      Remote_Name := To_Unbounded_String ("sub/file.txt");
      pragma Assert (Run and then Totals.Renamed = 1 and then Ada.Directories.Exists (Local_File));
      Ada.Directories.Delete_File (Local_File);
      pragma Assert (not Run and then Totals.Conflicts = 1);
      Policy.Propagate_Deletes := True;
      Version := To_Unbounded_String ("six");
      pragma Assert (not Run and then Totals.Conflicts = 1 and then Version = "six");
      Version := To_Unbounded_String ("two");
      pragma Assert (Run (True) and then Totals.Removed = 1 and then Version = "two");
      pragma Assert (Run and then Totals.Removed = 1 and then Length (Version) = 0);
      Files.Write_Raw_File (Local_File, "");
      pragma Assert (Run and then Sent = 4 and then Length (Remote_Data) = 0);
      Version := Null_Unbounded_String;
      pragma Assert (Run and then Totals.Removed = 1 and then not Ada.Directories.Exists (Local_File));
      pragma Assert (Run);
      Ada.Directories.Delete_Directory (Root & "/sub");
      Folder_ID := To_Unbounded_String ("replaced");
      pragma Assert (not Run and then Totals.Conflicts = 1);
      Folder_ID := To_Unbounded_String ("folder");
      pragma Assert (Run (True) and then Totals.Removed = 1 and then Folder_ID = "folder");
      pragma Assert (Run and then Totals.Removed = 1 and then Length (Folder_ID) = 0);
      Ada.Directories.Create_Directory (Root & "/sub");
      Folder_ID := To_Unbounded_String ("folder");
      pragma Assert (Run);
      Folder_ID := Null_Unbounded_String;
      pragma Assert (Run and then Totals.Removed = 1 and then not Ada.Directories.Exists (Root & "/sub"));
      Ada.Directories.Create_Directory (Root & "/sub");
      Folder_ID := To_Unbounded_String ("folder");
      Files.Write_Raw_File (Local_File, "new");
      pragma Assert (Run and then Sent = 5);
      Ada.Directories.Delete_File (Local_File);
      Ada.Directories.Delete_Directory (Root & "/sub");
      Version := To_Unbounded_String ("changed");
      pragma Assert (not Run and then Version = "changed" and then Folder_ID = "folder");
      Version := To_Unbounded_String ("two");
      pragma Assert (Run (True) and then Totals.Removed = 2 and then Folder_ID = "folder");
      pragma Assert (Run and then Totals.Removed = 2 and then Length (Folder_ID) = 0);
      Unsafe := True;
      pragma Assert (not Run and then not Ada.Directories.Exists (Base & "/escape"));
      Unsafe := False;
      Policy := (others => <>);
      Remote_Name := To_Unbounded_String ("top.txt");
      Files.Write_Raw_File (Root & "/top.txt", "first");
      Ada.Directories.Create_Directory (Root & "/sub");
      Changed := True;
      Listings := 0;
      Scoped := 0;
      pragma Assert (Run (Watch => True) and then Totals.Uploaded = 1 and then Totals.Folders = 1,
                     To_String (Diagnostic));
      Changed := False;
      pragma Assert (Run (Watch => True) and then Totals.Unchanged = 1, To_String (Diagnostic));
      pragma Assert (Listings = 1 and then Shallow = 1 and then Scoped = 1);
      Files.Write_Raw_File (Root & "/top.txt", "second version");
      pragma Assert (Run (Watch => True) and then Totals.Uploaded = 1);
      pragma Assert (Run (Watch => True) and then Totals.Unchanged = 1);
      pragma Assert (Listings = 1 and then Shallow = 2 and then Scoped = 1);
      --  An old subtree is unsafe if the same folder name has a different ID.
      Files.Write_Raw_File (Root & "/top.txt", "third");
      pragma Assert (Run (Watch => True) and then Totals.Uploaded = 1);
      Folder_ID := To_Unbounded_String ("replacement");
      pragma Assert (Run (Watch => True) and then Listings = 2 and then Shallow = 3);
      --  An interrupted publication leaves a complete staged file. Never
      --  trust its bytes or overwrite the user's retained recovery copy.
      Interrupted_Publish := True;
      Version := To_Unbounded_String ("next");
      Remote_Data := To_Unbounded_String ("new");
      pragma Assert (not Run and then Files.Read_Raw_File (Root & "/top.txt") = "third");
      Interrupted_Publish := False;
      Files.Write_Raw_File (To_String (Incoming), "stale");
      pragma Assert (Run and then Files.Read_Raw_File (Root & "/top.txt") = "new");
      pragma Assert (Files.Read_Raw_File (To_String (Incoming) & ".retained") = "stale");
      Version := To_Unbounded_String ("back");
      Remote_Data := To_Unbounded_String ("third");
      pragma Assert (Run);
      Version := To_Unbounded_String ("again");
      Remote_Data := To_Unbounded_String ("new");
      pragma Assert (Run and then Files.Read_Raw_File (Root & "/top.txt") = "new");
      Extra_Name := To_Unbounded_String ("sub/backup-remote-index-v1.notes");
      pragma Assert (Run (True) and then Totals.Downloaded = 1);
      Extra_Name := To_Unbounded_String ("sub/backup-remote-index-v1");
      pragma Assert (Run (True) and then Totals.Downloaded = 0);
      Extra_Name := Null_Unbounded_String;
      if Ada.Environment_Variables.Value ("BACKUP_TEST_PROTON_STRESS", "") = "1" then
         declare
            Name : Unbounded_String := To_Unbounded_String (Root);
            Before : constant Natural := Sent;
            Received_Before : constant Natural := Received;
         begin
            --  Exercise a deep tree on disk while the remote is offline, then
            --  require an exact plan and no writes on repeated previews.
            for Depth in 1 .. 40 loop
               Append (Name, "/d");
               Ada.Directories.Create_Directory (To_String (Name));
               for I in 1 .. 50 loop
                  Files.Write_Raw_File
                    (To_String (Name) & "/f" & Ada.Strings.Fixed.Trim (I'Image, Ada.Strings.Both), Depth'Image);
               end loop;
            end loop;
            Offline := True;
            Policy.Queue_Offline := True;
            for I in 1 .. 10 loop
               pragma Assert (not Run and then Totals.Deferred);
            end loop;
            Offline := False;
            for I in 1 .. 2 loop
               pragma Assert (Run (True) and then Totals.Uploaded = 2000 and then Totals.Folders = 40
                              and then Totals.Unchanged = 1, To_String (Diagnostic));
            end loop;
            pragma Assert (Sent = Before and then Received = Received_Before);
         end;
      end if;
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
           | Accounts.Trash_Page | Accounts.Latest_Event | Accounts.Volume_Events
           | Accounts.Shares | Accounts.Share_Details | Accounts.Access_List | Accounts.Public_Links
           | Accounts.Inbox_Page | Accounts.Invitation_Details | Accounts.Public_Keys | Accounts.Epoch_Proof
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

   procedure Check_Parts is
      package M renames Proton_Drive.Multipart;
      package IO renames Ada.Streams.Stream_IO;
      package Files renames Project_Tools.Files;
      use type Ada.Directories.File_Size;
      Dir : constant String := Hostkit.Fs.Create_Temporary_Directory ("backup-proton-parts-");
      Target : constant String := Dir & "/archive";
      Source : constant String := Dir & "/source";
      type Scenario is (Bad_Count, Short, Missing, Changed, Offline, Failed_Write, Raced, Valid, Large);
      Part : Natural := 0;
      Large_Hash : constant String := "d0e36557ea657beb6eceabdf41a519a51cb1b5a7b0ab4b24ed3746d25c960e9d";
      Mode : Scenario := Bad_Count;
      Hash : Unbounded_String;
      Message : Unbounded_String;

      procedure Write_First (Path : String; Tail : Boolean := False) is
         File : IO.File_Type;
         Block : constant Ada.Streams.Stream_Element_Array (1 .. 65_536) := [others => 7];
      begin
         IO.Create (File, IO.Out_File, Path);
         for I in 1 .. M.Part_Size / Block'Length loop
            IO.Write (File, Block);
         end loop;
         if Tail then
            IO.Write (File, [1 => 65]);
         end if;
         IO.Close (File);
      end Write_First;

      function Fetch (Leaf, Output : String; Limit : Ada.Directories.File_Size) return Proton_Drive.SDK_Status is
      begin
         pragma Assert (not Ada.Directories.Exists (Output));
         if Leaf = M.Marker then
            pragma Assert (Limit = 70);
            Part := 0;
            Files.Write_Raw_File
              (Output, (if Mode = Large then Large_Hash & " 65"
                        else To_String (Hash) & (if Mode = Bad_Count then " 65537" else " 2")));
         else
            pragma Assert (Limit = M.Part_Size and then Mode /= Bad_Count);
            Part := Part + 1;
            if Mode = Large then
               pragma Assert (Leaf = M.Part_Name (Large_Hash, Part));
               if Part <= 64 then
                  Write_First (Output);
               else
                  Files.Write_Raw_File (Output, "A");
               end if;
            elsif Leaf = Hash & "-1" then
               if Mode = Short then
                  Files.Write_Raw_File (Output, "short");
               else
                  Write_First (Output);
               end if;
            else
               pragma Assert (Leaf = Hash & "-2");
               if Mode = Missing then
                  return Proton_Drive.SDK_Not_Found;
               elsif Mode = Failed_Write then
                  raise Ada.Text_IO.Device_Error;
               elsif Mode = Offline then
                  return Proton_Drive.SDK_Offline;
               elsif Mode = Raced then
                  Files.Write_Raw_File (Target, "other writer");
               end if;
               Files.Write_Raw_File (Output, (if Mode = Changed then "B" else "A"));
            end if;
         end if;
         return Proton_Drive.SDK_Ok;
      end Fetch;

      function Run return Proton_Drive.SDK_Status is (M.Restore (Target, Fetch'Access, Message));
   begin
      pragma Assert (Dir /= "");
      Write_First (Source, True);
      Hash := To_Unbounded_String (Http_Client.Crypto.Digest_File_SHA256_Hex (Source));
      for Case_Id in Bad_Count .. Valid loop
         Mode := Case_Id;
         pragma Assert (Run = (case Mode is
                                 when Valid => Proton_Drive.SDK_Ok,
                                 when Missing => Proton_Drive.SDK_Not_Found,
                                 when Offline => Proton_Drive.SDK_Offline,
                                 when Raced | Failed_Write => Proton_Drive.SDK_Invalid_Config,
                                 when others => Proton_Drive.SDK_Content_Mismatch), To_String (Message));
         if Mode = Raced then
            pragma Assert (Files.Read_Raw_File (Target) = "other writer");
            Ada.Directories.Delete_File (Target);
         end if;
         pragma Assert (Ada.Directories.Exists (Target) = (Mode = Valid));
         pragma Assert (not Ada.Directories.Exists (Target & ".proton-chunk"));
         pragma Assert (not Ada.Directories.Exists (Target & ".proton-assembly"));
      end loop;
      pragma Assert (Run = Proton_Drive.SDK_Invalid_Config);
      pragma Assert (Http_Client.Crypto.Digest_File_SHA256_Hex (Target) = Hash);
      Ada.Directories.Delete_File (Target);
      Files.Write_Raw_File (Target & ".proton-assembly", "interrupted");
      pragma Assert (Run = Proton_Drive.SDK_Invalid_Config);
      pragma Assert (Files.Read_Raw_File (Target & ".proton-assembly") = "interrupted");
      Ada.Directories.Delete_File (Target & ".proton-assembly");
      if Ada.Environment_Variables.Value ("BACKUP_TEST_PROTON_LARGE", "") = "1" then
         Mode := Large;
         pragma Assert (Run = Proton_Drive.SDK_Ok and then Part = 65, To_String (Message));
         pragma Assert (Ada.Directories.Size (Target) = 2 ** 31 + 1);
         pragma Assert (not Ada.Directories.Exists (Target & ".proton-chunk"));
         pragma Assert (not Ada.Directories.Exists (Target & ".proton-assembly"));
      end if;
      Files.Delete_Tree (Dir);
   end Check_Parts;

   function Generate (Message : String) return Boolean is
     (SRP.Generate (4, "abc123", "yKlc5/CvObfoiw==", Message, Server, Random, Proofs));

   procedure Check_Packets is
      package PGP renames Proton_Drive.OpenPGP;
      Key : PGP.Key;
      Password : constant String := SRP.Key_Password ("fixture-password", "MDEyMzQ1Njc4OWFiY2RlZg==");
   begin
      pragma Assert (PGP.Unlock (Key_Armor, Password, Key));
      declare
         Session : PGP.Content_Key;
         Writes : Natural := 0;
         function Reject_Write (Data : PGP.Octets) return Boolean is
         begin
            pragma Assert (Data'Length > 0);
            Writes := Writes + 1;
            return False;
         end Reject_Write;
         function Read (Wire : String) return Boolean is
           (PGP.Read_Block (Session, Wire, Raw_Block_Hash (To_Unbounded_String (Wire)), Reject_Write'Access));
      begin
         pragma Assert (PGP.Unlock_Content (Key, Content_Packet, Content_Signature, Session));
         for I in 0 .. Cipher_0'Length - 1 loop
            pragma Assert (not Read (Cipher_0 (1 .. I)) and then Writes = 0);
         end loop;
         for I in 0 .. 255 loop
            if I /= Character'Pos (Cipher_0 (2)) then
               pragma Assert (not Read (Cipher_0 (1) & Ch (I) & Cipher_0 (3 .. Cipher_0'Last)) and then Writes = 0);
            end if;
         end loop;
         pragma Assert (not Read (Cipher_0) and then Writes = 1);
         PGP.Clear (Session);
      end;
      declare
         --  RFC 9580 X25519 v3 PKESK, independently computed using Node crypto
         --  with ephemeral bytes 0..31, session bytes 32..63 and Proton's v6 subkey.
         Expected : constant String :=
           "wVQDdi2WyHo9hxkZj0DFrbaPJWJK5bIU6nZ6bslNgp09e14a0bpvPiE4KF8p"
           & "CcQBU9kewTWeI19+E8exRrVu73nPXw1oBbvQddwuxUopuwWOgLQDZEs=";
         Wire, Signed : Unbounded_String;
         Session, Ephemeral : Ada.Streams.Stream_Element_Array (1 .. 32);
      begin
         for I in 0 .. 31 loop
            Session (Ada.Streams.Stream_Element_Offset (I + 1)) := Ada.Streams.Stream_Element (I + 32);
            Ephemeral (Ada.Streams.Stream_Element_Offset (I + 1)) := Ada.Streams.Stream_Element (I);
         end loop;
         CryptoLib.Random.Initialize_Deterministic (Random, Session);
         declare
            Message : constant String := PGP.Writer.Enclose (Random, Key, "shared-passphrase");
         begin
            CryptoLib.Random.Initialize_Deterministic (Random, Ephemeral);
            pragma Assert (PGP.Writer.Invite (Random, Key, Message, Mixed_Modern, Mixed_Email, Wire, Signed));
            pragma Assert (Wire = Expected and then Length (Signed) > 0);
            pragma Assert (not PGP.Writer.Invite (Random, Key, Message, Mixed_Modern, Modern_Email, Wire, Signed));
            pragma Assert (Length (Wire) = 0 and then Length (Signed) = 0);
            pragma Assert (not PGP.Writer.Invite (Random, Key, Message, Modern_Public, Modern_Email, Wire, Signed));
            pragma Assert (Length (Wire) = 0 and then Length (Signed) = 0);
         end;
      end;
      declare
         Owner, Public : PGP.Key;
         Token : Unbounded_String;
         Corrupt : String := GCM_V6;
         --  Base64 offsets in the 60-column v6 fixture after the armor header.
         Payload : constant Positive := Ada.Strings.Fixed.Index (Corrupt, ASCII.LF & ASCII.LF) + 2;
         Memory : constant Positive := Payload + 91 + 1;
         Tag : constant Positive := Payload + 156 + 2;
      begin
         pragma Assert (PGP.Unlock (GCM_V4, "gcm-test", Owner));
         pragma Assert (PGP.Open_Token (Owner, Token_Armor, Token) and then Token = "offline-address-token");
         pragma Assert (not PGP.Unlock (Mixed_Private, "wrong", Owner));
         pragma Assert (not PGP.Open_Token (Owner, Token_Armor, Token) and then Length (Token) = 0);
         pragma Assert (PGP.Unlock (Mixed_Private, "test-v6", Owner));
         pragma Assert (PGP.Import_Signer (V6_Public, Reader_Email, Public));
         pragma Assert (PGP.Verify (Public, "protected", PGP.Writer.Sign (Owner, "protected")));
         pragma Assert (PGP.Unlock (GCM_V6, "gcm-test", Owner));
         pragma Assert (PGP.Import_Signer (V6_Public, Reader_Email, Public));
         pragma Assert (PGP.Verify (Public, "protected", PGP.Writer.Sign (Owner, "protected")));
         --  A v6 parent without a signed GCM preference keeps the legacy profile.
         declare
            Child : PGP.Key;
            Session : PGP.Content_Key;
            Packet, Signature, Wire, Block_Signature : Unbounded_String;
            function Matches (Bytes : PGP.Octets) return Boolean is
               use Ada.Streams;
            begin
               return Bytes = [97, 98, 99];
            end Matches;
            Keys : PGP.Writer.Node_Data;
            Can_Invite : Boolean;
         begin
            CryptoLib.Random.Initialize_Production (Random);
            PGP.Writer.New_Content (Random, Owner, Session, Packet, Signature);
            pragma Assert (Length (Packet) = 116);
            PGP.Writer.Encrypt_Block (Random, Owner, Owner, Session, "abc", Wire, Block_Signature);
            pragma Assert (PGP.Verify_Block_Signature (Owner, Public, [97, 98, 99], To_String (Block_Signature)));
            pragma Assert (not PGP.Verify_Block_Signature (Owner, Public, [97, 98, 100], To_String (Block_Signature)));
            pragma Assert (PGP.Unlock_Content
              (Owner, "wVQDAAAAAAAAAAAZ" & Slice (Packet, 17, Length (Packet)), To_String (Signature), Session));
            pragma Assert (PGP.Read_Block (Session, To_String (Wire), Raw_Block_Hash (Wire), Matches'Access));
            PGP.Clear (Session);
            PGP.Writer.Generate (Random, Owner, Owner, Child, Keys, User_ID => Reader_Email);
            pragma Assert (PGP.Check_Certificate (To_String (Keys.Public_Key), Reader_Email, Can_Invite)'Length = 40
                           and then Can_Invite);
            pragma Assert (PGP.Open_Token (Owner, To_String (Keys.Token), Token) and then Length (Token) > 0);
            pragma Assert (PGP.Verify (Child, "child", PGP.Writer.Sign (Child, "child")));
            PGP.Clear (Child);
         end;
         pragma Assert (not PGP.Unlock (GCM_V6, "wrong", Owner));
         pragma Assert (not PGP.Open_Token (Owner, Token_Armor, Token) and then Length (Token) = 0);
         Corrupt (Tag) := (if Corrupt (Tag) = 'A' then 'B' else 'A');
         pragma Assert (not PGP.Unlock (Corrupt, "gcm-test", Owner));
         pragma Assert (not PGP.Verify (Owner, "offline-address-token", Sig_Armor));
         Corrupt := GCM_V6;
         pragma Assert (Corrupt (Memory) = 'G');
         Corrupt (Memory) := 'f';  --  Memory exponent 31 must fail before allocation.
         pragma Assert (not PGP.Unlock (Corrupt, "gcm-test", Owner));
         pragma Assert (not PGP.Verify (Owner, "offline-address-token", Sig_Armor));
         PGP.Clear (Owner);
         PGP.Clear (Public);
      end;
      declare
         Owner, Public : PGP.Key;
         Message, Signature, Wire, Acceptance, Token : Unbounded_String;
         Content, Reopened : PGP.Content_Key;
         Corrupt : String := V6_Private;
      begin
         pragma Assert (not PGP.Unlock (Short_AES, "wrong", Owner));
         pragma Assert (not PGP.Open_Token (Owner, Token_Armor, Token));
         pragma Assert (PGP.Unlock (Short_AES, "test-v6", Owner));
         CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
         Message := To_Unbounded_String (PGP.Writer.Enclose_Link_Password (Random, Owner, "example"));
         pragma Assert (PGP.Open_Token (Owner, To_String (Message), Token) and then Token = "example");
         pragma Assert (not PGP.Unlock (V6_Private, "wrong", Owner));
         pragma Assert (not PGP.Open_Token (Owner, Token_Armor, Token));
         pragma Assert (PGP.Unlock (V6_Private, "test-v6", Owner));
         pragma Assert (PGP.Import_Signer (V6_Public, Reader_Email, Public));
         declare
            Content : PGP.Content_Key;
            Reader : PGP.Key;
            Key_Data : constant String := "0123456789abcdef0123456789abcdef";
            Packet : constant String := Http_Client.Auth.Base64_Encode (AEAD_Key);
            Signed : constant String := PGP.Writer.Sign (Owner, Key_Data);
            Writes : Natural := 0;
            Expected_Length : Natural := 120;
            Damaged : String := AEAD_Block;
            Wrong : String := AEAD_Key;
            Hidden : constant String := Ch (193) & Ch (76) & Ch (6) & Ch (0) & AEAD_Key (38 .. AEAD_Key'Last);
            Anonymous : constant String := Http_Client.Auth.Base64_Encode (Hidden);
            --  The signed fixture uses a different ephemeral public key.
            --  Replace its first 39 bytes with the six-byte anonymous prefix.
            Start : constant Positive := Ada.Strings.Fixed.Index (AEAD_Signed, "wW0GIQ");
            Header : constant String := AEAD_Signed (1 .. Start - 1);
            Body_Text : constant String := AEAD_Signed (Start .. AEAD_Signed'Last);
            Unnamed : constant String := "wUwGABld" & AEAD_Signed (Start + 52 .. AEAD_Signed'Last);
            function Opens (Packets : String) return Boolean is
              (PGP.Open_Signed (Owner, Reader, Header & Packets, Token) and then Token = "shared-name.txt");
            function Store (Bytes : PGP.Octets) return Boolean is
               use Ada.Streams;
            begin
               Writes := Writes + 1;
               return Bytes'Length = Expected_Length and then (for all B of Bytes => B = Character'Pos ('x'));
            end Store;
            function Read (Data : String) return Boolean is
              (PGP.Read_Block (Content, Data, Raw_Block_Hash (To_Unbounded_String (Data)), Store'Access));
         begin
            pragma Assert (PGP.Import_Signer (Reader_Public, Reader_Email, Reader));
            pragma Assert (PGP.Open_Signed (Owner, Reader, AEAD_Signed, Token) and then Token = "shared-name.txt");
            pragma Assert (not PGP.Open_Signed (Owner, Public, AEAD_Signed, Token) and then Length (Token) = 0);
            Wrong (10) := (if Wrong (10) = 'A' then 'B' else 'A');
            pragma Assert (Opens (Unnamed));
            pragma Assert (Opens (Http_Client.Auth.Base64_Encode (Wrong) & Body_Text));
            pragma Assert (Opens (Anonymous & Body_Text));
            pragma Assert (Opens (Http_Client.Auth.Base64_Encode
              (Hidden (1 .. 77) & (if Hidden (78) = 'A' then 'B' else 'A')) & Unnamed));
            pragma Assert (not Opens (Http_Client.Auth.Base64_Encode
              (AEAD_Key (1 .. 110) & (if AEAD_Key (111) = 'A' then 'B' else 'A')) & Unnamed)
                           and then Length (Token) = 0);
            pragma Assert (not Opens (Packet & Body_Text) and then Length (Token) = 0);
            pragma Assert (not Opens (Content_Packet & Body_Text) and then Length (Token) = 0);
            pragma Assert (not Opens ("wUwGAQld" & AEAD_Signed (Start + 52 .. AEAD_Signed'Last))
                           and then Length (Token) = 0);
            declare
               Many : Unbounded_String;
            begin
               for I in 1 .. 31 loop
                  Append (Many, Http_Client.Auth.Base64_Encode (Wrong));
               end loop;
               pragma Assert (Opens (To_String (Many) & Body_Text));
               pragma Assert (not Opens (To_String (Many) & Anonymous & Body_Text) and then Length (Token) = 0);
            end;
            pragma Assert (PGP.Unlock_Content (Owner, Anonymous, Signed, Content));
            pragma Assert (Read (AEAD_Block) and then Writes = 1);
            pragma Assert (Read (Zip_Data) and then Writes = 2);
            pragma Assert (Read (Zlib_Data) and then Writes = 3);
            pragma Assert (Read (Bzip_Data) and then Writes = 4);
            pragma Assert (not Read (Short_Zip) and then not Read (Short_Zlib) and then not Read (Short_Bzip));
            pragma Assert (not Read (Trailing) and then not Read (Nested) and then Writes = 4);
            pragma Assert (not Read (Duplicate_Padding) and then not Read (Truncated_Padding) and then Writes = 4);
            Expected_Length := 506;
            pragma Assert (Read (Streamed_Block) and then Writes = 5);
            declare
               Message : constant String := "-----BEGIN PGP MESSAGE-----" & ASCII.LF & ASCII.LF
                 & Http_Client.Auth.Base64_Encode (AEAD_Key & Streamed_Block) & ASCII.LF
                 & "-----END PGP MESSAGE-----";
               Tail : constant Positive := Ada.Strings.Fixed.Index (V6_Public, "nQ8=" & ASCII.LF);
               Padded : constant String := V6_Public (1 .. Tail - 1) & "nQ/VAgcJ"
                 & V6_Public (Tail + 4 .. V6_Public'Last);
               Verifier : PGP.Key;
            begin
               pragma Assert (PGP.Open_Token (Owner, Message, Token) and then Token = String'(1 .. 506 => 'x'));
               pragma Assert (PGP.Import_Signer (Padded, Reader_Email, Verifier));
               pragma Assert (PGP.Verify (Verifier, Key_Data, Signed));
               PGP.Clear (Verifier);
            end;
            Expected_Length := 120;
            pragma Assert (PGP.Open_Token (Owner, Compressed_Token, Token) and then Token = "abc");
            pragma Assert (not PGP.Open_Token (Owner, Oversized_Token, Token) and then Length (Token) = 0);
            Writes := 0;
            pragma Assert (not PGP.Unlock_Content (Owner, Anonymous, Sig_Armor, Content));
            pragma Assert (not Read (AEAD_Block));
            pragma Assert (not PGP.Unlock_Content (Owner, Http_Client.Auth.Base64_Encode (Wrong), Signed, Content));
            pragma Assert (not Read (AEAD_Block));
            pragma Assert (PGP.Unlock_Content (Owner, Packet, Signed, Content));
            pragma Assert (Read (AEAD_Block) and then Writes = 1);
            for I in Damaged'Range loop
               if I in 4 | 7 | 50 | 119 | 145 | 215 then
                  Damaged (I) := (if Damaged (I) = 'A' then 'B' else 'A');
                  pragma Assert (not Read (Damaged) and then Writes = 1);
                  Damaged (I) := AEAD_Block (I);
               end if;
            end loop;
            Expected_Length := 119;
            for Mode in 1 .. 2 loop
               declare
                  Original : constant String := (if Mode = 1 then EAX_Block else OCB_Block);
                  Changed : String := Original;
               begin
                  pragma Assert (Read (Original) and then Writes = Mode + 1);
                  for I in Original'Range loop
                     if I in 50 | 119 | 145 | Original'Last then
                        Changed (I) := (if Original (I) = 'A' then 'B' else 'A');
                        pragma Assert (not Read (Changed) and then Writes = Mode + 1);
                        Changed (I) := Original (I);
                     end if;
                  end loop;
               end;
            end loop;
            Writes := 1;
            Expected_Length := 120;
            --  Independent single-chunk vector above the worker threshold.
            --  The 256 KiB ciphertext payload is all zeros to keep the fixture small.
            declare
               use Ada.Streams;
               Large : constant String :=
                   Ch (210) & Ch (255) & Ch (0) & Ch (4) & Ch (0) & Ch (80) & Ch (2) & Ch (9) & Ch (3)
                 & Ch (13) & Ch (190) & Ch (214) & Ch (195) & Ch (6) & Ch (124) & Ch (90) & Ch (197)
                 & Ch (49) & Ch (149) & Ch (252) & Ch (183) & Ch (58) & Ch (199) & Ch (76) & Ch (103)
                 & Ch (44) & Ch (102) & Ch (245) & Ch (26) & Ch (181) & Ch (170) & Ch (225) & Ch (73)
                 & Ch (150) & Ch (171) & Ch (150) & Ch (185) & Ch (233) & Ch (73) & Ch (95) & Ch (138)
                 & Ch (165) & Ch (128) & Ch (153) & Ch (219) & Ch (104) & Ch (240) & Ch (191) & Ch (182)
                 & Ch (158) & Ch (129) & Ch (66) & Ch (90) & Ch (175)
                 & String'(1 .. 262_144 => ASCII.NUL)
                 & Ch (193) & Ch (92) & Ch (101) & Ch (194) & Ch (21) & Ch (120) & Ch (54) & Ch (201)
                 & Ch (182) & Ch (70) & Ch (34) & Ch (41) & Ch (95) & Ch (64) & Ch (56) & Ch (55)
                 & Ch (117) & Ch (92) & Ch (8) & Ch (105) & Ch (231) & Ch (243) & Ch (1) & Ch (200)
                 & Ch (101) & Ch (85) & Ch (74) & Ch (134) & Ch (92) & Ch (53) & Ch (245) & Ch (85);
               --  Reframe the same authenticated body without changing its ciphertext.
               Streamed : constant String := Ch (210) & Ch (242) & Large (7 .. 262_150)
                 & Ch (230) & Large (262_151 .. 262_214) & Ch (228) & Large (262_215 .. Large'Last) & Ch (0);
               function Store_Large (Bytes : PGP.Octets) return Boolean is
                 (Bytes'Length = 262_144 and then Bytes (Bytes'First) = 209 and then Bytes (Bytes'Last) = 125);
            begin
               pragma Assert (PGP.Read_Block
                 (Content, Large, Raw_Block_Hash (To_Unbounded_String (Large)), Store_Large'Access));
               pragma Assert (PGP.Read_Block
                 (Content, Streamed, Raw_Block_Hash (To_Unbounded_String (Streamed)), Store_Large'Access));
               pragma Assert (not Read (Streamed (1 .. Streamed'Last - 1)));
               pragma Assert (not Read (Streamed & Ch (0)));
               pragma Assert (not Read (Ch (210) & Ch (254) & Streamed (3 .. Streamed'Last)));
               pragma Assert (not Read (Ch (210) & Ch (232) & Large (7 .. 262) & Ch (232)
                                        & Large (263 .. 518) & Ch (255) & Ch (0) & Ch (3) & Ch (254)
                                        & Ch (80) & Large (519 .. Large'Last)));
               pragma Assert (Writes = 1);
            end;
            CryptoLib.Random.Initialize_Deterministic (Random, [1 .. 32 => 42]);
            PGP.Writer.Encrypt_Block (Random, Owner, Owner, Content, String'(1 .. 120 => 'x'), Wire, Signature);
            pragma Assert (Http_Client.Auth.Base64_Encode (To_String (Wire)) = Expected_GCM);
            pragma Assert (Read (To_String (Wire)) and then Writes = 2);
            for Mode in 1 .. 2 loop
               declare
                  Direct : constant String := (if Mode = 1 then EAX_Direct else OCB_Direct);
                  Expected : constant String := (if Mode = 1 then Expected_EAX else Expected_OCB);
                  Parent, Child, Restored : PGP.Key;
                  Keys : PGP.Writer.Node_Data;
                  Encoded, Signed_Block, Password, Checked : Unbounded_String;
               begin
                  pragma Assert (PGP.Unlock (With_Direct_Signature (Direct), "test-v6", Parent));
                  CryptoLib.Random.Initialize_Deterministic (Random, [1 .. 32 => 42]);
                  PGP.Writer.Encrypt_Block (Random, Parent, Parent, Content, String'(1 .. 120 => 'x'),
                                            Encoded, Signed_Block);
                  pragma Assert (Http_Client.Auth.Base64_Encode (To_String (Encoded)) = Expected);
                  pragma Assert (Read (To_String (Encoded)) and then Writes = Mode + 2);
                  pragma Assert (PGP.Open_Token (Parent, To_String (Signed_Block), Checked));
                  CryptoLib.Random.Initialize_Production (Random);
                  PGP.Writer.Generate (Random, Parent, Parent, Child, Keys, User_ID => Reader_Email);
                  pragma Assert (PGP.Open_Token (Parent, To_String (Keys.Token), Password));
                  pragma Assert (PGP.Unlock (To_String (Keys.Private_Key), To_String (Password), Restored));
                  Encoded := To_Unbounded_String (PGP.Writer.Seal (Random, Child, Child, "child"));
                  pragma Assert (PGP.Open_Signed (Restored, Child, To_String (Encoded), Checked)
                                 and then Checked = "child");
                  pragma Assert (not PGP.Writer.Invite
                    (Random, Parent, To_String (Keys.Token), V6_Public, Reader_Email, Encoded, Signed_Block));
                  pragma Assert (PGP.Writer.Invite
                    (Random, Parent, To_String (Keys.Token), To_String (Keys.Public_Key), Reader_Email,
                     Encoded, Signed_Block));
                  PGP.Clear (Restored);
                  PGP.Clear (Child);
                  PGP.Clear (Parent);
               end;
            end loop;
            pragma Assert (PGP.Open_Token (Owner, To_String (Signature), Token) and then Length (Token) > 0);
            for Method in Compression_Signatures'Range loop
               declare
                  Parent, Child, Restored : PGP.Key;
                  Keys : PGP.Writer.Node_Data;
                  Encoded, Signed_Block, Password, Wrapped, Proof : Unbounded_String;
                  Session : PGP.Content_Key;
                  procedure Round_Trip
                    (Recipient : PGP.Key; Size : Positive; V4 : Boolean := False; Compress : Boolean := True)
                  is
                     Before : constant Natural := Writes;
                  begin
                     Expected_Length := Size;
                     PGP.Writer.New_Content (Random, Recipient, Session, Wrapped, Proof);
                     pragma Assert (Length (Wrapped) = (if V4 then 128 elsif Method = 4 then 116 else 148)
                                    and then Length (Proof) > 0);
                     PGP.Writer.Encrypt_Block (Random, Recipient, Parent, Session, String'(1 .. Size => 'x'),
                                               Encoded, Signed_Block);
                     pragma Assert (PGP.Open_Token (Recipient, To_String (Signed_Block), Token));
                     if not Compress then
                        pragma Assert (Length (Encoded) > Size);
                     elsif Size = 1 then
                        pragma Assert (Length (Encoded) = (if Method = 4 then 52 else 79));
                     else
                        pragma Assert (Length (Encoded) < Size / 2);
                     end if;
                     pragma Assert (PGP.Read_Block (Session, To_String (Encoded), Raw_Block_Hash (Encoded),
                                                    Store'Access) and then Writes = Before + 1);
                     PGP.Clear (Session);
                  end Round_Trip;
               begin
                  pragma Assert (PGP.Unlock
                    (With_Direct_Signature (Compression_Signatures (Method)), "test-v6", Parent));
                  Round_Trip (Parent, 1);
                  Round_Trip (Parent, 131_072);
                  if Method in 2 | 4 then
                     declare
                        Email : constant String := "AAAAAAAAAAAAAAAAAAAAAAAA@example.invalid";
                        Can_Invite : Boolean;
                     begin
                        PGP.Writer.Generate (Random, Parent, Parent, Child, Keys, User_ID => Email);
                        pragma Assert (PGP.Check_Certificate (To_String (Keys.Public_Key), Email, Can_Invite)'Length
                                       = (if Method = 4 then 40 else 64) and then Can_Invite);
                        pragma Assert (PGP.Open_Token (Parent, To_String (Keys.Token), Password));
                        pragma Assert (PGP.Unlock (To_String (Keys.Private_Key), To_String (Password), Restored));
                        Round_Trip (Child, 4_096, V4 => Method = 4);
                        Round_Trip (Restored, 4_096, V4 => Method = 4);
                        if Method = 4 then
                           --  Alter only the user ID. Legacy restore still works,
                           --  but the failed certification cannot enable compression.
                           declare
                              Changed : String := To_String (Keys.Private_Key);
                              Pos : constant Positive := Ada.Strings.Fixed.Index (Changed, "QUFBQUFBQUFB");
                           begin
                              Changed (Pos) := 'R';
                              PGP.Clear (Restored);
                              pragma Assert (PGP.Unlock (Changed, To_String (Password), Restored));
                              Round_Trip (Restored, 4_096, V4 => True, Compress => False);
                           end;
                        end if;
                        PGP.Clear (Restored);
                        PGP.Clear (Child);
                     end;
                  end if;
                  PGP.Clear (Parent);
               end;
            end loop;
            declare
               function Check (Bytes : PGP.Octets) return Boolean is
                  use Ada.Streams;
               begin
                  return Bytes'Length = 131_072 and then (for all B of Bytes => B = Character'Pos ('y'));
               end Check;
               Previous : Unbounded_String;
            begin
               CryptoLib.Random.Initialize_Production (Random);
               for I in 1 .. 2 loop
                  PGP.Writer.Encrypt_Block
                    (Random, Owner, Owner, Content, String'(1 .. 131_072 => 'y'), Wire, Signature);
                  pragma Assert (PGP.Read_Block (Content, To_String (Wire), Raw_Block_Hash (Wire), Check'Access));
                  pragma Assert (Wire /= Previous);
                  Previous := Wire;
               end loop;
            end;
            PGP.Clear (Content);
            PGP.Clear (Reader);
         end;
         --  Create and reopen a folder and then a child file using its restored key.
         declare
            Folder, Restored, Child, File_Key, Verifier : PGP.Key;
            Folder_Data, File_Data : PGP.Writer.Node_Data;
            Secret, Checked, Encrypted : Unbounded_String;
            Can_Invite : Boolean;
            function Matches (Bytes : PGP.Octets) return Boolean is
               use Ada.Streams;
            begin
               return Bytes = [112, 97, 121, 108, 111, 97, 100];
            end Matches;
         begin
            CryptoLib.Random.Initialize_Production (Random);
            PGP.Writer.Generate (Random, Owner, Key, Folder, Folder_Data, User_ID => Reader_Email);
            pragma Assert (PGP.Check_Certificate
                             (To_String (Folder_Data.Public_Key), Reader_Email, Can_Invite)'Length = 64
                           and then Can_Invite);
            pragma Assert (PGP.Import_Signer (To_String (Folder_Data.Public_Key), Reader_Email, Verifier));
            pragma Assert (PGP.Open_Token (Owner, To_String (Folder_Data.Token), Secret));
            pragma Assert (PGP.Verify (Key, To_String (Secret), To_String (Folder_Data.Token_Signature)));
            pragma Assert (not PGP.Verify (Owner, To_String (Secret), To_String (Folder_Data.Token_Signature)));
            pragma Assert (PGP.Unlock (To_String (Folder_Data.Private_Key), To_String (Secret), Restored));
            Encrypted := To_Unbounded_String (PGP.Writer.Seal (Random, Folder, Folder, "folder-hash-key"));
            pragma Assert (PGP.Open_Signed (Restored, Verifier, To_String (Encrypted), Checked)
                           and then Checked = "folder-hash-key");
            PGP.Writer.Generate (Random, Restored, Owner, Child, File_Data, Use_SHA512 => True);
            pragma Assert (PGP.Open_Token (Restored, To_String (File_Data.Token), Checked));
            pragma Assert (Checked /= Secret);
            pragma Assert (PGP.Verify (Public, To_String (Checked), To_String (File_Data.Token_Signature)));
            pragma Assert (not PGP.Unlock (To_String (File_Data.Private_Key), To_String (Secret), File_Key));
            pragma Assert (not PGP.Verify (File_Key, "failed", Sig_Armor));
            pragma Assert (PGP.Unlock (To_String (File_Data.Private_Key), To_String (Checked), File_Key));
            PGP.Writer.New_Content (Random, Child, Content, Wire, Signature);
            pragma Assert (Length (Wire) = 148);
            pragma Assert (PGP.Unlock_Content (File_Key, To_String (Wire), To_String (Signature), Reopened));
            PGP.Writer.Encrypt_Block (Random, Child, Owner, Content, "payload", Wire, Signature);
            pragma Assert (PGP.Read_Block (Reopened, To_String (Wire), Raw_Block_Hash (Wire), Matches'Access));
            pragma Assert (PGP.Open_Token (File_Key, To_String (Signature), Checked) and then Length (Checked) > 0);
            PGP.Clear (Content);
            PGP.Clear (Reopened);
            PGP.Clear (Verifier);
            PGP.Clear (Folder);
            PGP.Clear (Restored);
            PGP.Clear (Child);
            PGP.Clear (File_Key);
         end;
         Signature := To_Unbounded_String (PGP.Writer.Sign (Owner, "v6-manifest"));
         pragma Assert (PGP.Verify (Public, "v6-manifest", To_String (Signature)));
         pragma Assert (not PGP.Verify (Public, "changed", To_String (Signature)));
         pragma Assert (PGP.Writer.Sign (Owner, "v6-manifest") /= Signature);
         CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
         Message := To_Unbounded_String (PGP.Writer.Seal (Random, Owner, Owner, "v6-name"));
         pragma Assert (PGP.Open_Signed (Owner, Public, To_String (Message), Token) and then Token = "v6-name");
         pragma Assert (not PGP.Open_Signed (Key, Public, To_String (Message), Token));
         Message := To_Unbounded_String (PGP.Writer.Seal (Random, Key, Owner, "legacy-reader"));
         pragma Assert (PGP.Open_Signed (Key, Public, To_String (Message), Token) and then Token = "legacy-reader");
         Message := To_Unbounded_String (PGP.Writer.Enclose (Random, Owner, "share"));
         pragma Assert (PGP.Open_Token (Owner, To_String (Message), Token) and then Token = "share");
         pragma Assert (not PGP.Writer.Invite
                          (Random, Owner, To_String (Message), Mixed_Modern, Mixed_Email, Wire, Signature));
         pragma Assert (Length (Wire) = 0 and then Length (Signature) = 0);
         pragma Assert (PGP.Writer.Invite
                          (Random, Owner, To_String (Message), V6_Public, Reader_Email, Wire, Signature));
         pragma Assert (Length (Wire) = 148);
         pragma Assert (PGP.Writer.Accept_Invitation
                          (Owner, V6_Public, Reader_Email, To_String (Wire), To_String (Signature), Acceptance));
         pragma Assert (Length (Acceptance) > 0);
         PGP.Writer.New_Content (Random, Owner, Content, Wire, Signature);
         pragma Assert (Length (Wire) = 148);
         pragma Assert (PGP.Unlock_Content (Owner, To_String (Wire), To_String (Signature), Reopened));
         PGP.Writer.Encrypt_Block (Random, Owner, Owner, Reopened, "payload", Wire, Signature);
         pragma Assert (Length (Wire) > 0 and then Length (Signature) > 0);
         PGP.Clear (Content);
         PGP.Clear (Reopened);
         Corrupt (Corrupt'Last - 50) := (if Corrupt (Corrupt'Last - 50) = 'A' then 'B' else 'A');
         pragma Assert (not PGP.Unlock (Corrupt, "test-v6", Owner));
         pragma Assert (not PGP.Open_Token (Owner, To_String (Message), Token) and then Length (Token) = 0);
         PGP.Clear (Public);
         PGP.Clear (Owner);
      end;
      declare
         Reader : PGP.Key;
         Acceptance, Token : Unbounded_String;
      begin
         pragma Assert (PGP.Import_Signer (Reader_Public, Reader_Email, Reader));
         pragma Assert (PGP.Verify (Reader, "shared-name.txt", Reader_Signature));
         pragma Assert (not PGP.Verify (Reader, "other-name.txt", Reader_Signature));
         pragma Assert (not PGP.Verify (Reader, "offline-address-token", Sig_Armor));
         pragma Assert (PGP.Open_Signed (Key, Reader, Reader_Message, Token) and then Token = "shared-name.txt");
         pragma Assert (not PGP.Open_Signed (Key, Reader, Reader_Bad_Salt, Token) and then Length (Token) = 0);
         pragma Assert (PGP.Writer.Accept_Invitation
                          (Key, Reader_Public, Reader_Email, Reader_Invitation, Reader_Inviter_Signature, Acceptance)
                        and then Length (Acceptance) > 0);
         pragma Assert (PGP.Import_Signer (Modern_Public, Modern_Email, Reader));
         pragma Assert (not PGP.Open_Signed (Key, Reader, Reader_Message, Token) and then Length (Token) = 0);
         pragma Assert (not PGP.Import_Signer (Reader_Public, Modern_Email, Reader));
         pragma Assert (not PGP.Verify (Reader, "shared-name.txt", Reader_Signature));
         PGP.Clear (Reader);
      end;
      declare
         Manifest : constant Unbounded_String := 16_777_216 * 'm';
         Signature : constant String := PGP.Writer.Sign (Key, To_String (Manifest));
      begin
         pragma Assert (PGP.Verify (Key, To_String (Manifest), Signature));
         CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
         declare
            Sizes : constant Unbounded_String := 524_288 * "4194304,";
            Attr : constant String := PGP.Writer.Seal (Random, Key, Key, To_String (Sizes));
         begin
            pragma Assert (Attr'Length > Length (Sizes));
         end;
      end;
      PGP.Clear (Key);
   end Check_Packets;

begin
   --  The checks compare the English messages of the programs they start.
   Ada.Environment_Variables.Set ("LC_ALL", "C");
   Ada.Environment_Variables.Clear ("BACKUP_PROTON_KT_EPOCH");
   Ada.Environment_Variables.Clear ("BACKUP_PROTON_KT_TREE_HASH");
   declare
      package KT renames Proton_Drive.Transparency;
      --  draft-irtf-cfrg-vrf-10 Appendix A.3
      Key : constant String := "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a";
      Proof : constant String :=
        "8657106690b5526245a92b003bb079ccd1a92130477671f6fc01ad16f26f723f5e8bd1839b414219"
        & "e8626d393787a192241fc442e6569e96c462f62b8079b9ed83ff2ee21c90c7c398802fdeebea4001";
   begin
      declare
         Root : constant String := "a914f8762a91c1aa19bedfeb4ba055b156153bd3306ca47d440a9028f86fe7eb";
         Left : constant String := "c601b5a328173130d83028f0b94adcc95ee722e38b807fa330dca98bb7a3f469";
         VRF : constant String (1 .. 128) := [others => '0'];
         Neighbors : Unbounded_String := To_Unbounded_String ("[");
         Doc : Jsonlib.Documents.Document;
         Error : Jsonlib.Errors.Error_Info;
      begin
         for I in 1 .. 254 loop
            Append (Neighbors, "null,");
         end loop;
         Jsonlib.Parsers.Parse (To_String (Neighbors) & "null,null]", Doc, Error);
         pragma Assert (KT.Verify_Path (Doc, Doc.Root, Root, VRF, "data", 1, 7, False));
         pragma Assert (not KT.Verify_Path (Doc, Doc.Root, Root, VRF, "tampered", 1, 7, False));
         Jsonlib.Parsers.Parse (To_String (Neighbors) & """" & Left & """,null]", Doc, Error);
         pragma Assert (KT.Verify_Path (Doc, Doc.Root, Root, VRF, "", 2, 7, True));
         pragma Assert (not KT.Verify_Path (Doc, Doc.Root, Root, VRF, "", 4, 7, True));
         pragma Assert (not KT.Verify_Path (Doc, Doc.Root, Root, VRF, "", 2, 7, False));
         pragma Assert (not KT.Verify_Path (Doc, Doc.Root, Root, "invalid", "", 2, 7, True));
         pragma Assert (not KT.Verify_Path (Doc, Doc.Root, Left, VRF, "", 2, 7, True));
         for I in 1 .. 4 loop
            Jsonlib.Parsers.Parse
              (To_String (Neighbors) & (case I is
                                          when 1 => "null]", when 2 => "null,null,null]",
                                          when 3 => "true,null]", when others => """gg"",null]"), Doc, Error);
            pragma Assert (not Jsonlib.Errors.Failed (Error));
            pragma Assert (not KT.Verify_Path (Doc, Doc.Root, Root, VRF, "data", 1, 7, False));
         end loop;
      end;
      pragma Assert (KT.Canonical ("A.b-_C+test@Example.org") = "abc@example.org");
      if Ada.Environment_Variables.Value ("BACKUP_TEST_SODIUM", "") = "1" then
         pragma Assert (KT.Verify_VRF ("", Proof, Key) =
                          "90cf1df3b703cce59e2a35b925d411164068269d7b2d29f3301c03dd757876ff"
                          & "66b71dda49d2de59d03450451af026798e8f81cd2e333de5cdf4f3e140fdd8ae");
         pragma Assert (KT.Verify_VRF ("other", Proof, Key) = "");
         pragma Assert (KT.Verify_VRF ("", Proof, KT.Production_Key) = "");
         pragma Assert (KT.Verify_VRF ("", Proof (1 .. 159), Key) = "");
         pragma Assert (KT.Verify_VRF ("", Proof, "invalid") = "");
      end if;
   end;
   Check_Retries;
   Check_Parts;
   Ada.Environment_Variables.Clear ("BACKUP_PROTON_KEYRING_ACCOUNT");
   Ada.Environment_Variables.Clear ("BACKUP_PROTON_PARALLEL_READS");
   Ada.Environment_Variables.Clear ("BACKUP_PROTON_PARALLEL_WRITES");
   Check_Trees;
   pragma Assert (Accounts.Upload_Block_Size (0) = 0);
   pragma Assert (Accounts.Upload_Block_Size (1) = 262_144);
   pragma Assert (Accounts.Upload_Block_Size (4_294_967_296) = 262_144);
   pragma Assert (Accounts.Upload_Block_Size (4_294_967_297) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (68_719_476_736) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (68_719_476_737) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (274_877_906_944) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (274_877_906_945) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (549_755_813_888) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (549_755_813_889) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (1_099_511_627_776) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (1_099_511_627_777) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (2_199_023_255_552) = 4_194_304);
   pragma Assert (Accounts.Upload_Block_Size (2_199_023_255_553) = 0);
   Check_Packets;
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
   pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic)
                  = Proton_Drive.SDK_Operations_Unavailable and then not Code_Sent);
   Flow := Invalid_Challenge;
   declare
      procedure Reject (Body_Text : String) is
      begin
         Raw_Challenge := To_Unbounded_String (Body_Text);
         Challenge_Count := 0;
         pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic) = Proton_Drive.SDK_HTTP_Failed);
         pragma Assert (Challenge_Count = 1 and then Calls = 0 and then not Code_Sent);
         pragma Assert (Index (Diagnostic, "private-token") = 0);
      end Reject;
      procedure Reject_URL (URL : String) is
      begin
         Reject ("{""Code"":9001,""Details"":{""HumanVerificationMethods"":[""captcha""],""WebUrl"":"""
                 & URL & """}}");
      end Reject_URL;
   begin
      Reject_URL ("http://verify.proton.me/private-token");
      Reject_URL ("https://verify.proton.me.invalid/private-token");
      Reject_URL ("https://verify.proton.me@invalid.example/private-token");
      Reject_URL ("https://verify.proton.me/private-token\n");
      Reject_URL ("https://verify.proton.me/" & [1 .. 4096 => 'x']);
      Reject ("{""Code"":9001,""Details"":{""HumanVerificationMethods"":[null]}}");
      Reject ("{""Code"":9001,""Details"":{""HumanVerificationMethods"":{}}}");
      for I in 1 .. 63 loop
         Reject ("{""Code"":9001,""Details"":{""HumanVerificationMethods"":[" & I'Image);
      end loop;
   end;
   Challenge_Count := 0;
   Flow := Invalid_Token;
   pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic) = Proton_Drive.SDK_Invalid_Config);
   pragma Assert (Challenge_Count = 1 and then Index (Diagnostic, "private token") = 0);
   Challenge_Count := 0;
   Flow := Captcha_Code;
   Methods := (others => True);
   pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic, Used => Methods'Access)
                  = Proton_Drive.SDK_HTTP_Failed and then Flow = SMS_Code);
   pragma Assert (not Methods.Captcha and then not Methods.Security_Key);
   pragma Assert (Challenge_Count = 2);
   Challenge_Count := 0;
   Flow := Captcha_Success;
   pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic,
                              Prefer => (Captcha => True, others => False), Used => Methods'Access)
                  = Proton_Drive.SDK_Ok);
   pragma Assert (Methods.Captcha and then not Methods.Security_Key);
   pragma Assert (Challenge_Count = 2 and then Flow = Complete and then Calls = 3);
   Calls := 0;
   CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
   for Test in Foreign_RP .. Hardware loop
      Factor := Test;
      Touches := 0;
      Calls := 0;
      CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
      pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic,
                                 Prefer => (Security_Key => True, others => False), Used => Methods'Access)
                     = (if Test = Hardware then Proton_Drive.SDK_Ok else Proton_Drive.SDK_Provider_Missing),
                     To_String (Diagnostic));
      pragma Assert (Calls = (if Test = Hardware then 3 else 2)
                     and then Touches = (if Test = Foreign_RP then 0 else 1));
      pragma Assert (Methods.Security_Key = (Test = Hardware) and then not Methods.Captcha);
      pragma Assert (Index (Diagnostic, "fixture signature") = 0);
   end loop;
   Factor := TOTP;
   Calls := 0;
   CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
   Challenge_Count := 0;
   Flow := SMS_Code;
   pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic)
                  = Proton_Drive.SDK_HTTP_Failed and then Code_Sent);
   Challenge_Count := 0;
   Flow := Email_Code;
   Code_Sent := False;
   pragma Assert (Mock.Start ("user", Secret'Access, Random, Item, Diagnostic, Used => Methods'Access)
                  = Proton_Drive.SDK_Ok);
   pragma Assert (not Methods.Security_Key and then not Methods.Captcha);
   pragma Assert (Flow = Complete and then Code_Sent);
   pragma Assert (Mock.Bootstrap (Item, Diagnostic) = Proton_Drive.SDK_Ok and then Calls = 6);
   declare
      Dir : constant String := Hostkit.Fs.Create_Temporary_Directory ("backup-proton-account-");
      Path : constant String := Dir & "/account";
   begin
      pragma Assert (Dir /= "");
      pragma Assert (Accounts.Save (Path, "test-only", Item, Diagnostic));
      pragma Assert (Accounts.Refreshed (Item) and then Length (Diagnostic) = 0);
      --  What a crash during a save leaves must not block later saves.
      Project_Tools.Files.Write_Raw_File (Path & ".new", "partial");
      pragma Assert (Accounts.Save (Path, "test-only", Item, Diagnostic, Replacing => True));
      Ada.Directories.Delete_File (Path & ".new");
      pragma Assert (not Accounts.Save (Path, "different", Item, Diagnostic));
      pragma Assert (Length (Diagnostic) > 0);
      pragma Assert (not Accounts.Load (Path, "different", Item, Diagnostic));
      pragma Assert (Accounts.Load (Path, "test-only", Item, Diagnostic));
      pragma Assert (not Accounts.Refreshed (Item));
      pragma Assert (Accounts.Save (Path, "test-only", Item, Diagnostic, Replacing => True));
      pragma Assert (Mock.Bootstrap (Item, Diagnostic) = Proton_Drive.SDK_Ok and then Calls = 7);
      declare
         package PGP renames Proton_Drive.OpenPGP;
         Signer : PGP.Key;
         Pin : constant String := "EC469A178ECAB132D974B7AC3FD31D6446973186";
         Valid : constant String :=
           "[{""Primary"":1,""Flags"":3,""Fingerprint"":""ec469a178ecab132d974b7ac3fd31d6446973186"","
           & """SHA256Fingerprints"":[""0ea3be6d9949b143ff1406e76857fbc13e5b388908b382d715fb094d4c12ba66""]}]";
         Output : constant String := Dir & "/owner.asc";
         List, Certificate : Unbounded_String;
         Before : constant Natural := Calls;
         Saves : Natural := 0;
         function Persist (Updated : in out Accounts.Account) return Boolean is
            Reason : Unbounded_String;
         begin
            Saves := Saves + 1;
            return Accounts.Save (Path, "test-only", Updated, Reason, Replacing => True);
         end Persist;
         function Discover (ID : String := ""; Email : String := Creator_Email; Save : String := "")
           return Proton_Drive.SDK_Status is
           (Mock.Lookup_Key (Item, Email, ID, List, Certificate, Diagnostic, Save, Persist => Persist'Access));
      begin
         pragma Assert (PGP.Unlock (Key_Armor, SRP.Key_Password ("fixture-password", "MDEyMzQ1Njc4OWFiY2RlZg=="),
                                    Signer));
         Prepare_List (Signer, Valid);
         pragma Assert (Discover ("short") = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Discover (Save => Output) = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Discover (Email => "bad") = Proton_Drive.SDK_Invalid_Config and then Calls = Before);
         pragma Assert (Discover (Email => "x+test&other@example.invalid") = Proton_Drive.SDK_Crypto_Unavailable);
         Ada.Environment_Variables.Set ("BACKUP_PROTON_KT_EPOCH", "42");
         pragma Assert (Discover = Proton_Drive.SDK_Invalid_Config);
         Ada.Environment_Variables.Set ("BACKUP_PROTON_KT_TREE_HASH", [1 .. 64 => '0']);
         pragma Assert (Discover = Proton_Drive.SDK_Crypto_Unavailable and then Saves = 0);
         Ada.Environment_Variables.Clear ("BACKUP_PROTON_KT_EPOCH");
         Ada.Environment_Variables.Clear ("BACKUP_PROTON_KT_TREE_HASH");
         pragma Assert (Discover = Proton_Drive.SDK_Ok and then Length (Certificate) = 0);
         pragma Assert (List = "ec469a178ecab132d974b7ac3fd31d6446973186 signing" & ASCII.LF);
         pragma Assert (Discover ([1 .. 40 => '0'], Save => Output) = Proton_Drive.SDK_Not_Found);
         for Test in Disabled_Key .. Invalid_List loop
            Lookup_Mode := Test;
            if Test = Disabled_Key then
               declare
                  Disabled : String := Valid;
               begin
                  Disabled (Ada.Strings.Fixed.Index (Disabled, ":3,") + 1) := '1';
                  Prepare_List (Signer, Disabled);
               end;
            else
               Prepare_List (Signer, Valid);
            end if;
            pragma Assert (Discover (Pin, Save => Output) =
                             (if Test in Disabled_Key | Unverified_Only then Proton_Drive.SDK_Not_Found
                              elsif Test = Invalid_List then Proton_Drive.SDK_HTTP_Failed
                              else Proton_Drive.SDK_Crypto_Unavailable), Test'Image);
            pragma Assert (Length (Certificate) = 0 and then Length (List) = 0);
            pragma Assert (not Ada.Directories.Exists (Output));
         end loop;
         Lookup_Mode := Current_Key;
         declare
            Corrupt_Hash : String := Valid;
         begin
            Corrupt_Hash (Ada.Strings.Fixed.Index (Valid, "0ea3be")) := '1';
            Prepare_List (Signer, Corrupt_Hash);
            pragma Assert (Discover (Pin, Save => Output) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (not Ada.Directories.Exists (Output));
         end;
         pragma Assert (Saves = 0);
         Prepare_List (Signer, Valid);
         declare
            Old_Signature : constant Unbounded_String := List_Signature;
            Earlier : Accounts.Account;
            Public : PGP.Key;
            Alternate : constant String := "[ " & Valid (2 .. Valid'Last);
            Conflict_Signature, Latest : Unbounded_String;
            First, Second : aliased Long_Long_Integer;
         begin
            pragma Assert (Discover (Pin) = Proton_Drive.SDK_Ok and then Saves = 1);
            Earlier := Item;
            pragma Assert (PGP.Import_Signer (Creator_Public, Creator_Email, Public));
            delay 1.1;
            --  Sign two distinct representations within one clock second.
            for Attempt in 1 .. 5 loop
               Prepare_List (Signer, Valid);
               Latest := List_Signature;
               Conflict_Signature := To_Unbounded_String (PGP.Writer.Sign_Key_List (Signer, Alternate));
               pragma Assert (PGP.Verify_Key_List (Public, Valid, To_String (Latest), First'Access));
               pragma Assert (PGP.Verify_Key_List (Public, Alternate, To_String (Conflict_Signature), Second'Access));
               exit when First = Second;
            end loop;
            pragma Assert (First = Second and then First > 0);
            pragma Assert (Discover (Pin) = Proton_Drive.SDK_Ok and then Saves = 2);
            pragma Assert (Accounts.Load (Path, "test-only", Item, Diagnostic));
            List_Signature := Old_Signature;
            pragma Assert (Discover = Proton_Drive.SDK_Crypto_Unavailable and then Length (List) = 0);
            pragma Assert (Discover (Pin, Save => Output) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Length (Certificate) = 0 and then Saves = 2 and then not Ada.Directories.Exists (Output));
            --  A stale process cannot publish even its previously accepted list.
            pragma Assert (Mock.Lookup_Key (Earlier, Creator_Email, Pin, List, Certificate, Diagnostic, Output,
                                            Persist => Persist'Access) = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (not Ada.Directories.Exists (Output) and then Saves = 3);
            List_Data := To_Unbounded_String (Alternate);
            List_Signature := Conflict_Signature;
            pragma Assert (Discover (Pin, Save => Output) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (not Ada.Directories.Exists (Output) and then Saves = 3);
            List_Data := To_Unbounded_String (Valid);
            List_Signature := Latest;
            pragma Assert (Discover = Proton_Drive.SDK_Ok and then Saves = 3);
            PGP.Clear (Public);
         end;
         PGP.Clear (Signer);
         pragma Assert (Discover (Pin, Save => Output) = Proton_Drive.SDK_Ok and then Certificate = Creator_Public);
         pragma Assert (Discover (Pin, Save => Output) = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Creator_Public);
         pragma Assert (not Ada.Directories.Exists (Output & ".new"));
         Ada.Directories.Delete_File (Output);
         List_Data := To_Unbounded_String (Mixed_Data);
         List_Signature := To_Unbounded_String (Mixed_Signature);
         pragma Assert (Discover (Email => Mixed_Email) = Proton_Drive.SDK_Ok);
         pragma Assert (List = Mixed_V6_Pin & " signing+encryption" & ASCII.LF
                        & Mixed_Pin & " signing+encryption" & ASCII.LF and then Length (Certificate) = 0);
         pragma Assert (Discover (Mixed_V6_Pin, Mixed_Email) = Proton_Drive.SDK_Ok and then Certificate = Mixed_Modern);
         pragma Assert (Discover (Mixed_Pin, Mixed_Email) = Proton_Drive.SDK_Ok and then Certificate = Mixed_Legacy);
         --  Alter the direct signature, UID certification, subkey and binding independently.
         for Marker in 1 .. 4 loop
            declare
               Target : constant String :=
                 (case Marker is
                     when 1 => "Po+cyidA",
                     when 2 => "VCOY7Jzm",
                     when 3 => "B5bC0WUs",
                     when others => "JknRI+Y5");
            begin
               Replace_Element (Companion, Ada.Strings.Fixed.Index (Mixed_Modern, Target), 'A');
               pragma Assert (Discover (Email => Mixed_Email) = Proton_Drive.SDK_Crypto_Unavailable);
               pragma Assert (Length (List) = 0 and then Length (Certificate) = 0);
               Companion := To_Unbounded_String (Mixed_Modern);
            end;
         end loop;
         --  The v4 signature remains valid when only the v6 co-signature changes.
         Replace_Element (List_Signature, Ada.Strings.Fixed.Index (Mixed_Signature, "2vrKRNti"), 'A');
         pragma Assert (Discover (Email => Mixed_Email) = Proton_Drive.SDK_Crypto_Unavailable);
         List_Signature := To_Unbounded_String (Mixed_Signature);
         Replace_Element (List_Signature, 330, (if Element (List_Signature, 330) = 'A' then 'B' else 'A'));
         pragma Assert (Discover (Email => Mixed_Email) = Proton_Drive.SDK_Crypto_Unavailable);
         List_Data := To_Unbounded_String (Modern_Data);
         List_Signature := To_Unbounded_String (Modern_Signature);
         pragma Assert (Discover (Email => Modern_Email) = Proton_Drive.SDK_Ok);
         pragma Assert (List = Modern_Pin & " verification-only" & ASCII.LF and then Length (Certificate) = 0);
         pragma Assert (Discover (Mixed_V6_Pin, Modern_Email, Output) = Proton_Drive.SDK_Not_Found);
         pragma Assert (not Ada.Directories.Exists (Output));
         pragma Assert (Discover (Modern_Pin, Modern_Email, Output) = Proton_Drive.SDK_Ok);
         pragma Assert (Certificate = Modern_Public
                        and then Project_Tools.Files.Read_Raw_File (Output) = Modern_Public);
         Ada.Directories.Delete_File (Output);
         List_Signature := To_Unbounded_String (Modern_Previous);
         pragma Assert (Discover (Modern_Pin, Modern_Email, Output) = Proton_Drive.SDK_Crypto_Unavailable);
         pragma Assert (not Ada.Directories.Exists (Output) and then Length (Certificate) = 0);
         List_Signature := To_Unbounded_String (Mixed_Signature);
         pragma Assert (Discover (Email => Modern_Email) = Proton_Drive.SDK_Crypto_Unavailable);
      end;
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
         function Change (Action : Accounts.Drive_Action; ID : String; Group : String := "members")
                          return Proton_Drive.SDK_Status is
           (Mock.Bootstrap (Item, Diagnostic, Remote_Path => Group, Destination => ID, Action => Action,
                            Share_ID => "share1"));
         function List (Folder : String := ""; Recursive : Boolean := False) return Proton_Drive.SDK_Status is
         begin
            Paths := Null_Unbounded_String;
            return Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect'Access,
                                   Remote_Path => Folder, Recursive => Recursive);
         end List;
      begin
         Mode := Good;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, Visit => Collect'Access, Action => Accounts.List_Inbox)
                        = Proton_Drive.SDK_Ok and then Paths = "s1 one folder" & ASCII.LF & "s2 two file" & ASCII.LF);
         Paths := Null_Unbounded_String;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, Action => Accounts.Decline_Invite,
                                        Share_ID => "s1", Destination => "two") /= Proton_Drive.SDK_Ok);
         pragma Assert (not Declined);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, Action => Accounts.Decline_Invite,
                                        Share_ID => "s2", Destination => "two") = Proton_Drive.SDK_Ok
                        and then Declined);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, Visit => Collect'Access, Action => Accounts.List_Access,
                                        Remote_Path => "links", Share_ID => "share1") = Proton_Drive.SDK_Ok
                        and then Paths = "link1 viewer fixture@example.invalid" & ASCII.LF);
         Paths := Null_Unbounded_String;
         pragma Assert (Change (Accounts.Set_Editor, "link1", "links") = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Change (Accounts.Revoke_Access, "link1", "links") = Proton_Drive.SDK_Ok and then Revoked);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, Visit => Collect'Access, Action => Accounts.List_Access,
                                        Remote_Path => "members", Share_ID => "share1") = Proton_Drive.SDK_Ok
                        and then Paths = "recipient viewer fixture@example.invalid" & ASCII.LF);
         Paths := Null_Unbounded_String;
         pragma Assert (Change (Accounts.Revoke_Access, "unknown") = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Change (Accounts.Resend_Invite, "recipient") = Proton_Drive.SDK_Invalid_Config);
         pragma Assert (Change (Accounts.Set_Editor, "recipient") = Proton_Drive.SDK_Ok and then Access_Role = '6');
         pragma Assert (Change (Accounts.Set_Viewer, "recipient") = Proton_Drive.SDK_Ok and then Access_Role = '4');
         pragma Assert (Change (Accounts.Resend_Invite, "pending", "invitations") = Proton_Drive.SDK_Ok);
         pragma Assert (Change (Accounts.Set_Viewer, "outside", "external-invitations") = Proton_Drive.SDK_HTTP_Failed);
         pragma Assert (Change (Accounts.Revoke_Access, "recipient") = Proton_Drive.SDK_Ok and then Removed);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, Visit => Collect'Access, Action => Accounts.List_Shares)
                        = Proton_Drive.SDK_Ok and then Paths = "share1 v" & ASCII.LF);
         Paths := Null_Unbounded_String;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect'Access, Share_ID => "share1")
                        = Proton_Drive.SDK_Ok and then Paths = Name & "/" & ASCII.LF, To_String (Diagnostic));
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect'Access, Share_ID => "other")
                        /= Proton_Drive.SDK_Ok);
         Paths := Null_Unbounded_String;
         declare
            Tree : aliased Accounts.Tree_Identity;
            function Bound_List return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect'Access,
                               Remote_Path => Name, Recursive => True, Observe => Observe'Access,
                               Tree => Tree'Access));
         begin
            pragma Assert (Bound_List = Proton_Drive.SDK_Ok and then Paths = Name & "=r/abc");
            pragma Assert (Length (Tree.Owner) = 64 and then Length (Tree.Folder) = 64);
            Tree.Folder := To_Unbounded_String ("wrong-folder");
            pragma Assert (Bound_List = Proton_Drive.SDK_Invalid_Config);
            Tree.Owner := To_Unbounded_String ("wrong-user");
            Tree.Folder := Null_Unbounded_String;
            pragma Assert (Bound_List = Proton_Drive.SDK_Invalid_Config and then Tree.Folder = "");
         end;
         Historical := True;
         pragma Assert (List (Name) = Proton_Drive.SDK_Ok and then Paths = Name & ASCII.LF);
         Inactive := True;
         pragma Assert (List (Name) = Proton_Drive.SDK_Crypto_Unavailable);
         Historical := False;
         Historical_User := True;
         pragma Assert (List (Name) = Proton_Drive.SDK_Crypto_Unavailable);
         Inactive := False;
         pragma Assert (List (Name) = Proton_Drive.SDK_Ok and then Paths = Name & ASCII.LF);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                                        Action => Accounts.Make_Folder) = Proton_Drive.SDK_Crypto_Unavailable);
         Historical_User := False;
         pragma Assert (List (Name) = Proton_Drive.SDK_Ok and then Paths = Name & ASCII.LF);
         pragma Assert (List (Recursive => True) = Proton_Drive.SDK_Ok);
         pragma Assert (Paths = Name & "/" & ASCII.LF & Name & "/" & Name & ASCII.LF);
         pragma Assert (List (Name, True) = Proton_Drive.SDK_Ok and then Paths = Name & ASCII.LF);
         pragma Assert (List ("missing") = Proton_Drive.SDK_Not_Found and then Length (Paths) = 0);
         pragma Assert (List (Name & "/" & Name) = Proton_Drive.SDK_Invalid_Config and then Length (Paths) = 0);
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Name,
                                        Destination => Dir & "/split", Action => Accounts.Restore_Parts)
                        = Proton_Drive.SDK_Not_Found, To_String (Diagnostic));
         pragma Assert (not Ada.Directories.Exists (Dir & "/split"));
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
         procedure Check_Shared_Restores with No_Inline is
            package PGP renames Proton_Drive.OpenPGP;
            Creator, Recipient : PGP.Key;
            Token : Unbounded_String;
            Entropy : CryptoLib.Random.Random_Source;
            Wrong : String := Creator_Public;
            Acceptance : Unbounded_String;
            function Send (Certificate : String) return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Action => Accounts.Invite_Viewer,
                               Share_ID => "share1", Signer_Email => "recipient@example.com",
                               Signer_Armor => Certificate));
            function Join (Certificate : String) return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Action => Accounts.Accept_Invite,
                               Share_ID => "share1", Destination => "incoming", Signer_Email => Creator_Email,
                               Signer_Armor => Certificate));
            function Secondary
              (Keys : PGP.Writer.Node_Data; Active, Trusted : Boolean) return Unbounded_String is
              (To_Unbounded_String
                 (",{""Primary"":0,""Active"":" & (if Active then "1" else "0")
                  & ",""PrivateKey"":""" & Escaped (To_String (Keys.Private_Key))
                  & """,""Token"":""" & Escaped (To_String (Keys.Token))
                  & """,""Signature"":"""
                  & Escaped (if Trusted then To_String (Keys.Token_Signature) else Sig_Armor) & """}"));
            Trusted : Accounts.Contributor_Lists.Vector;
            function Shared (Email, Armor : String) return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                               Destination => Output, Share_ID => "share1", Report => Report'Access,
                               Resume => True, Signer_Email => Email, Signer_Armor => Armor, Contributors => Trusted));
            procedure Check_Contributor is
               Editor : PGP.Key;
               Keys : PGP.Writer.Node_Data;
               Address : constant String := "editor@example.com";
               Hashes : constant String := Raw_Block_Hash (To_Unbounded_String (Cipher_0))
                 & Raw_Block_Hash (To_Unbounded_String (Cipher_1));
            begin
               PGP.Writer.Generate (Entropy, Creator, Creator, Editor, Keys, User_ID => Address);
               Revision_Author := To_Unbounded_String (Address);
               Contributor_Manifest := To_Unbounded_String (PGP.Writer.Sign (Editor, Hashes));
               Storage_Calls := 0;
               pragma Assert (Shared (Creator_Email, Creator_Public) /= Proton_Drive.SDK_Ok);
               Trusted.Append (Accounts.Contributor'(Revision_Author, To_Unbounded_String (Creator_Public)));
               pragma Assert (Shared (Creator_Email, Creator_Public) /= Proton_Drive.SDK_Ok);
               Trusted.Clear;
               Trusted.Append (Accounts.Contributor'(Revision_Author, Keys.Public_Key));
               Trusted.Append (Accounts.Contributor'(Revision_Author, Keys.Public_Key));
               pragma Assert (Shared (Creator_Email, Creator_Public) /= Proton_Drive.SDK_Ok);
               Trusted.Delete_Last;
               --  An editor can sign a revision, never the owner's share passphrase.
               Rotated_Signature := To_Unbounded_String (PGP.Writer.Sign (Editor, To_String (Token)));
               pragma Assert (Shared (Creator_Email, Creator_Public) /= Proton_Drive.SDK_Ok);
               Rotated_Signature := Null_Unbounded_String;
               Revision_Author := To_Unbounded_String (Creator_Email);
               pragma Assert (Shared (Creator_Email, Creator_Public) /= Proton_Drive.SDK_Ok);
               pragma Assert (Storage_Calls = 0 and then not Ada.Directories.Exists (Output));
               Revision_Author := To_Unbounded_String (Address);
               pragma Assert (Shared (Creator_Email, Creator_Public) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
               pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
               Ada.Directories.Delete_File (Output);
               PGP.Clear (Editor);
               Trusted.Clear;
               Revision_Author := To_Unbounded_String (Creator_Email);
               Contributor_Manifest := Null_Unbounded_String;
            end Check_Contributor;
         begin
            CryptoLib.Random.Initialize_Deterministic (Entropy, Pattern);
            pragma Assert (PGP.Unlock (Key_Armor, SRP.Key_Password ("fixture-password", "MDEyMzQ1Njc4OWFiY2RlZg=="),
                                       Creator));
            pragma Assert (PGP.Open_Token (Creator, Token_Armor, Token));
            declare
               Ephemeral : PGP.Key;
               function Fingerprint (Certificate, Email : String; Encrypt : Boolean := False) return String is
                  Can_Invite : Boolean;
                  Value : constant String := PGP.Check_Certificate (Certificate, Email, Can_Invite);
               begin
                  pragma Assert (Can_Invite = Encrypt);
                  return Value;
               end Fingerprint;
               Short_Lived : PGP.Writer.Node_Data;
               Altered : String := Creator_Public;
            begin
               pragma Assert (Fingerprint (Creator_Public, Creator_Email) = "ec469a178ecab132d974b7ac3fd31d6446973186");
               pragma Assert (Fingerprint (Mixed_Modern, Mixed_Email, Encrypt => True) = Mixed_V6_Pin);
               pragma Assert (Fingerprint (Modern_Public, Modern_Email) = Modern_Pin);
               pragma Assert (Fingerprint (Bare_Primary, Creator_Email) = "");
               pragma Assert (Fingerprint (Creator_Public, "other@example.com") = "");
               Altered (Ada.Strings.Fixed.Index (Altered, "U9mZmx") + 1) := '8';
               pragma Assert (Fingerprint (Altered, Creator_Email) = "");
               declare
                  End_Pos : constant Positive := Ada.Strings.Fixed.Index (Creator_Public, "4gQ=");
                  Revoked : constant String :=
                    Creator_Public (1 .. End_Pos - 1) & "4gTCAgQg"
                    & Creator_Public (End_Pos + 4 .. Creator_Public'Last);
               begin
                  pragma Assert (Fingerprint (Revoked, Creator_Email) = "");
               end;
               PGP.Writer.Generate (Entropy, Creator, Creator, Ephemeral, Short_Lived,
                                    User_ID => "recipient@example.com", Lifetime => 1);
               delay 1.1;
               pragma Assert (Fingerprint (To_String (Short_Lived.Public_Key), "recipient@example.com") = "");
               pragma Assert (Send (To_String (Short_Lived.Public_Key)) = Proton_Drive.SDK_Crypto_Unavailable);
               PGP.Clear (Ephemeral);
               PGP.Writer.Generate (Entropy, Creator, Creator, Recipient, Recipient_Keys,
                                    User_ID => "recipient@example.com");
               pragma Assert (Fingerprint (To_String (Recipient_Keys.Public_Key), "recipient@example.com",
                                           Encrypt => True)'Length = 40);
            end;
            Recipient_Token := To_Unbounded_String (PGP.Writer.Enclose (Entropy, Recipient, To_String (Token)));
            pragma Assert (Send (Creator_Public) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Length (Sent_Invite) = 0);
            declare
               List, Selected : Unbounded_String;
               Public : PGP.Key;
               Info : constant PGP.Certificate_Info := PGP.Inspect_Certificate
                 (To_String (Recipient_Keys.Public_Key), "recipient@example.com", Public);
               Pin : constant String := To_String (Info.Fingerprint);
               Data : constant String :=
                 "[{""Primary"":1,""Flags"":3,""Fingerprint"":""" & Pin & """,""SHA256Fingerprints"":["""
                 & To_String (Info.Primary_Hash) & """,""" & To_String (Info.Subkey_Hash) & """]}]";
            begin
               pragma Assert (Length (Info.Subkey_Hash) = 64 and then Pin'Length = 40);
               Prepare_List (Creator, Data);
               pragma Assert (Mock.Lookup_Key (Item, "recipient@example.com", Pin, List, Selected, Diagnostic)
                              = Proton_Drive.SDK_Crypto_Unavailable and then Length (Selected) = 0);
               Prepare_List (Recipient, Data);
               pragma Assert (PGP.Verify_Key_List (Public, Data, To_String (List_Signature)));
               pragma Assert (Mock.Lookup_Key (Item, "recipient@example.com", Pin, List, Selected, Diagnostic)
                              = Proton_Drive.SDK_Ok);
               pragma Assert (List = Pin & " signing+encryption" & ASCII.LF);
               pragma Assert (Send (To_String (Selected)) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            end;
            pragma Assert (not PGP.Writer.Accept_Invitation
              (Creator, Creator_Public, Creator_Email, To_String (Invite_Packet),
                To_String (Invite_Signature), Acceptance));
            pragma Assert (Length (Acceptance) = 0);
            pragma Assert (not PGP.Writer.Accept_Invitation
              (Recipient, Creator_Public, Creator_Email, To_String (Invite_Packet),
                "AAAA", Acceptance));
            pragma Assert (Length (Acceptance) = 0);
            pragma Assert (PGP.Writer.Accept_Invitation
              (Recipient, Creator_Public, Creator_Email, To_String (Invite_Packet),
                To_String (Invite_Signature), Acceptance));
            pragma Assert (Length (Acceptance) > 120);
            declare
               Session : PGP.Content_Key;
               Wire, Encrypted : Unbounded_String;
               function Fields (Data : String) return Unbounded_String is
               begin
                  PGP.Writer.Encrypt_Block (Entropy, Creator, Creator, Session, Data, Wire, Encrypted);
                  pragma Assert (Length (Wire) > 0);
                  return To_Unbounded_String
                    ("""SignatureEmail"":""" & Creator_Email & """,""EncSignature"":"""
                     & Escaped (To_String (Encrypted)) & """,");
               end Fields;
            begin
               pragma Assert (PGP.Unlock_Content (Creator, Content_Packet, Content_Signature, Session));
               Valid_Block_Fields := Fields (Expected (1 .. 6));
               Swapped_Block_Fields := Fields (Expected (7 .. Expected'Last));
               PGP.Clear (Session);
            end;
            --  The old key still decrypts this share and signed the root and manifest.
            --  Only the new address key signed the current share passphrase.
            declare
               Recent : PGP.Key;
               Keys : PGP.Writer.Node_Data;
            begin
               CryptoLib.Random.Initialize_Production (Entropy);
               PGP.Writer.Generate (Entropy, Creator, Creator, Recent, Keys, User_ID => Creator_Email);
               Rotated_Signature := To_Unbounded_String (PGP.Writer.Sign (Recent, To_String (Token)));
               PGP.Clear (Recent);
               Extra_Address := Secondary (Keys, False, True);
               pragma Assert (Shared ("", "") = Proton_Drive.SDK_Crypto_Unavailable);
               Extra_Address := Secondary (Keys, True, False);
               pragma Assert (Shared ("", "") = Proton_Drive.SDK_Crypto_Unavailable);
               Extra_Address := Secondary (Keys, True, True);
               pragma Assert (Shared (Creator_Email, Creator_Public) = Proton_Drive.SDK_Crypto_Unavailable);
               pragma Assert (not Ada.Directories.Exists (Output));
               pragma Assert (Shared ("", "") = Proton_Drive.SDK_Ok, To_String (Diagnostic));
               pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
               Ada.Directories.Delete_File (Output);
               Extra_Address := Null_Unbounded_String;
               Rotated_Signature := Null_Unbounded_String;
               Storage_Calls := 0;
               Revisions := 0;
            end;
            Foreign_Share := True;
            Wrong (Ada.Strings.Fixed.Index (Wrong, "G3vN")) := 'H';
            pragma Assert (Join (Wrong) = Proton_Drive.SDK_Crypto_Unavailable and then not Joined);
            pragma Assert (Join (Creator_Public) = Proton_Drive.SDK_Ok and then Joined, To_String (Diagnostic));
            pragma Assert (Join (Creator_Public) = Proton_Drive.SDK_Not_Found);
            pragma Assert (Shared ("", "") = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Shared ("other@example.com", Creator_Public) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Shared (Creator_Email, Wrong) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Shared (Creator_Email, Key_Armor) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (not Ada.Directories.Exists (Output));
            First_Block_Fields := Valid_Block_Fields;
            pragma Assert (Shared (Creator_Email, Creator_Public) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            First_Block_Fields := Null_Unbounded_String;
            Check_Report (Accounts.Downloaded, "r");
            pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
            Ada.Directories.Delete_File (Output);
            Check_Contributor;
            --  Interrupt a pinned shared restore, then rotate the local recipient.
            Mode := Bad_Block;
            pragma Assert (Shared (Creator_Email, Creator_Public) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Project_Tools.Files.Read_Raw_File (Cached) = Cipher_0);
            Mode := Good;
            declare
               Saved : constant String := Project_Tools.Files.Read_Raw_File (Pin);
               Prior : constant PGP.Writer.Node_Data := Recipient_Keys;
               Prior_Token : constant Unbounded_String := Recipient_Token;
               Current_Key : PGP.Key;
               Text : Unbounded_String;
               Before : constant Natural := Revisions;
            begin
               Storage_Calls := 0;
               pragma Assert (PGP.Open_Signed (Creator, Recipient, Saved, Text));
               PGP.Writer.Generate (Entropy, Creator, Creator, Current_Key, Recipient_Keys,
                                    User_ID => "recipient@example.com");
               Recipient_Token := To_Unbounded_String (PGP.Writer.Enclose (Entropy, Current_Key, To_String (Token)));
               PGP.Clear (Current_Key);
               Extra_Address := Secondary (Prior, False, True);
               pragma Assert (Shared (Creator_Email, Creator_Public) = Proton_Drive.SDK_Invalid_Config);
               Extra_Address := Secondary (Prior, True, False);
               pragma Assert (Shared (Creator_Email, Creator_Public) = Proton_Drive.SDK_Invalid_Config);
               pragma Assert (Project_Tools.Files.Read_Raw_File (Pin) = Saved);
               Extra_Address := Secondary (Prior, True, True);
               --  An external creator can sign remote metadata but cannot authorize a local checkpoint.
               Project_Tools.Files.Write_Raw_File (Pin, PGP.Writer.Seal (Entropy, Creator, Creator, To_String (Text)));
               pragma Assert (Shared (Creator_Email, Creator_Public) = Proton_Drive.SDK_Invalid_Config);
               pragma Assert (Revisions = Before and then Storage_Calls = 0
                              and then not Ada.Directories.Exists (Output));
               Project_Tools.Files.Write_Raw_File (Pin, Saved);
               pragma Assert (Shared (Creator_Email, Creator_Public) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
               Check_Report (Accounts.Downloaded, "r", Resumed => True);
               pragma Assert (Report.Reused_Blocks = 1 and then Report.Downloaded_Blocks = 1);
               pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
               pragma Assert (not Ada.Directories.Exists (Pin) and then not Ada.Directories.Exists (Cached));
               Ada.Directories.Delete_File (Output);
               Extra_Address := Null_Unbounded_String;
               Recipient_Keys := Prior;
               Recipient_Token := Prior_Token;
            end;
            PGP.Clear (Creator);
            PGP.Clear (Recipient);
            Foreign_Share := False;
            Storage_Calls := 0;
            Revisions := 0;
         end Check_Shared_Restores;

         procedure Check_Publishing with No_Inline is
            Settings : Accounts.Link_Options;
            function Publish (ID : String := ""; Edit : Boolean := False) return Proton_Drive.SDK_Status is
              (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Destination => ID, Report => Report'Access,
                               Action => (if Edit then Accounts.Link_Editor else Accounts.Link_Viewer),
                               Share_ID => "share1", Link_Settings => Settings));
            URL : Unbounded_String;
         begin
            Mode := Listing;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password",
                                           Remote_Path => "offline-folder-hash-key",
                                           Action => Accounts.Share_Node, Report => Report'Access)
                           = Proton_Drive.SDK_Ok and then Report.Share_ID = "created", To_String (Diagnostic));
            Mode := Good;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Share_ID => "share1",
                                           Action => Accounts.External_Editor, Signer_Email => "guest@example.org")
                           = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Settings := (4_102_444_800, True, To_Unbounded_String ("private-link-password"));
            pragma Assert (Publish = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            URL := Report.Public_URL;
            pragma Assert (Index (URL, "https://drive.proton.me/urls/abc#") = 1
                           and then Index (URL, "private-link-password") = 0);
            pragma Assert (Publish /= Proton_Drive.SDK_Ok and then Link_Writes = 1);
            pragma Assert (Publish ("other") /= Proton_Drive.SDK_Ok and then Link_Writes = 1);
            Settings := (others => <>);
            pragma Assert (Publish ("link1", True) = Proton_Drive.SDK_Ok and then Report.Public_URL = URL,
                           To_String (Diagnostic));
            Settings.Replace_Password := True;
            pragma Assert (Publish ("link1") = Proton_Drive.SDK_Ok and then Report.Public_URL = URL
                           and then Link_Writes = 3, To_String (Diagnostic));
            Corrupt_Confirmation := True;
            pragma Assert (Publish ("link1", True) = Proton_Drive.SDK_HTTP_Failed and then Link_Writes = 4);
            pragma Assert (Length (Report.Public_URL) = 0 and then Index (Diagnostic, "https://") = 0
                           and then Index (Diagnostic, "private-link-password") = 0);
            Corrupt_Confirmation := False;
            Published := Null_Unbounded_String;
         end Check_Publishing;
      begin
         Check_Shared_Restores;
         Check_Publishing;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Destination => Output,
                                        Share_ID => "share1") /= Proton_Drive.SDK_Ok);
         pragma Assert (not Ada.Directories.Exists (Output));
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Destination => Output,
                                        Share_ID => "fileShare", Report => Report'Access, Resume => True)
                        = Proton_Drive.SDK_Ok, To_String (Diagnostic));
         Check_Report (Accounts.Downloaded, "r");
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
         Ada.Directories.Delete_File (Output);
         Storage_Calls := 0;
         Revisions := 0;
         pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                        Destination => Output, Share_ID => "share1", Report => Report'Access)
                        = Proton_Drive.SDK_Ok, To_String (Diagnostic));
         Check_Report (Accounts.Downloaded, "r");
         pragma Assert (Project_Tools.Files.Read_Raw_File (Output) = Expected);
         Ada.Directories.Delete_File (Output);
         Storage_Calls := 0;
         Revisions := 0;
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
            First_Block_Fields := Swapped_Block_Fields;
            pragma Assert (Pinned (Inspect => True) = Proton_Drive.SDK_Crypto_Unavailable);
            pragma Assert (Storage_Calls = 0 and then not Ada.Directories.Exists (Output));
            pragma Assert (Project_Tools.Files.Read_Raw_File (Cached) = Cipher_0);
            First_Block_Fields := To_Unbounded_String ("""EncSignature"":"""",");
            pragma Assert (Pinned (Inspect => True) = Proton_Drive.SDK_Crypto_Unavailable);
            First_Block_Fields := To_Unbounded_String ("""SignatureEmail"":""other@example.invalid"",");
            pragma Assert (Pinned (Inspect => True) = Proton_Drive.SDK_Crypto_Unavailable);
            First_Block_Fields := Valid_Block_Fields;
            pragma Assert (Pinned (Override_ID => "r") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Pinned (Inspect => True) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            First_Block_Fields := Null_Unbounded_String;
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
         Parallel_Test := True;
         Ada.Environment_Variables.Set ("BACKUP_PROTON_PARALLEL_READS", "2");
         pragma Assert (Download = Proton_Drive.SDK_Ok and then Storage_Calls = 2);
         Ada.Environment_Variables.Clear ("BACKUP_PROTON_PARALLEL_READS");
         Parallel_Test := False;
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
            Env.Set ("BACKUP_PROTON_KEYRING_ACCOUNT", "test");
            pragma Assert (Stored = Proton_Drive.SDK_Provider_Missing);
            Env.Clear ("BACKUP_PROTON_KEYRING_ACCOUNT");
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
            Ada.Environment_Variables.Set ("BACKUP_PROTON_KIB_PER_SECOND", "invalid");
            pragma Assert (Send = Proton_Drive.SDK_Invalid_Config);
            Ada.Environment_Variables.Clear ("BACKUP_PROTON_KIB_PER_SECOND");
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
            declare
               function Shared_Write (Email : String; Guarded : Boolean := False) return Proton_Drive.SDK_Status is
                 (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Target,
                                  Destination => Output, Share_ID => "share1", Require_Missing => Guarded,
                                  Action => (if Guarded then Accounts.Sync_File else Accounts.Upload_With_Parents),
                                  Signer_Email => Email, Signer_Armor => Creator_Public));
            begin
               Foreign_Share := True;
               Created_Folders := 0;
               pragma Assert (Shared_Write ("wrong@example.com") /= Proton_Drive.SDK_Ok);
               pragma Assert (Created_Folders = 0 and then Drafts = 2 and then Commits = 2);
               pragma Assert (Shared_Write (Creator_Email) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
               pragma Assert (Created_Folders = 2 and then Drafts = 3 and then Commits = 3);
               --  Reopen both locally signed folders beneath the pinned root.
               pragma Assert (Shared_Write (Creator_Email, True) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
               pragma Assert (Created_Folders = 2 and then Drafts = 4 and then Commits = 4);
               Drafts := 2;
               Commits := 2;
               Foreign_Share := False;
            end;
            Building_Path := False;
            Empty_Test := True;
            pragma Assert (Send (Dir & "/empty.zip", "empty.txt", Accounts.Sync_File, True, False)
                           = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Empty_Test := False;
            Pair_Test := True;
            Ada.Environment_Variables.Set ("BACKUP_PROTON_PARALLEL_WRITES", "2");
            pragma Assert (Send (Output, "pairs.zip", Accounts.Upload, False, False)
                           = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Reject_Pair := True;
            Ada.Environment_Variables.Set ("BACKUP_PROTON_PARALLEL_WRITES", "4");
            pragma Assert (Send (Output, "rejected.zip", Accounts.Upload, False, True)
                           = Proton_Drive.SDK_HTTP_Failed and then Commits = 4);
            Reject_Pair := False;
            Sparse_Test := True;
            pragma Assert (Pinned_Upload ("rejected.zip") = Proton_Drive.SDK_Ok
                           and then Report.Reused_Blocks = 1 and then Report.Missing_Blocks = 1,
                           To_String (Diagnostic));
            pragma Assert (Pinned_Upload ("rejected.zip", False) = Proton_Drive.SDK_Ok
                           and then Report.Reused_Blocks = 1 and then Report.Uploaded_Blocks = 1
                           and then Commits = 5, To_String (Diagnostic));
            Pair_Test := False;
            Ada.Environment_Variables.Clear ("BACKUP_PROTON_PARALLEL_WRITES");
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
            function Original_Key (Active : Boolean) return Unbounded_String is
              (To_Unbounded_String
                 (",{""Primary"":0,""Active"":" & (if Active then "1" else "0")
                  & ",""PrivateKey"":""" & Escaped (Child_Armor) & """,""Token"":""" & Escaped (Token_Armor)
                  & """,""Signature"":""" & Escaped (Sig_Armor) & """}"));
            procedure Check_Fresh_Write is
               package PGP renames Proton_Drive.OpenPGP;
               User_Key, Primary : PGP.Key;
               Entropy : CryptoLib.Random.Random_Source;
            begin
               pragma Assert (PGP.Unlock (Key_Armor, SRP.Key_Password ("fixture-password", "MDEyMzQ1Njc4OWFiY2RlZg=="),
                                          User_Key));
               CryptoLib.Random.Initialize_Production (Entropy);
               PGP.Writer.Generate (Entropy, User_Key, User_Key, Primary, Recipient_Keys,
                                    User_ID => "fixture@example.invalid");
               --  Leave the share wrapped for the original address key.
               Recipient_Token := Null_Unbounded_String;
               Mode := Writing;
               Extra_Address := Original_Key (False);
               pragma Assert (Retry = Proton_Drive.SDK_Crypto_Unavailable);
               pragma Assert (Drafts = 1 and then Sends = 2 and then Commits = 1);
               Extra_Address := Original_Key (True);
               pragma Assert (Retry = Proton_Drive.SDK_Ok, To_String (Diagnostic));
               pragma Assert (Drafts = 2 and then Sends = 4 and then Commits = 2);
               declare
                  Hashes : constant String := Raw_Block_Hash (Uploaded (1)) & Raw_Block_Hash (Uploaded (2));
               begin
                  pragma Assert (PGP.Verify (Primary, Hashes, To_String (Sent_Manifest)));
                  pragma Assert (not PGP.Verify (User_Key, Hashes, To_String (Sent_Manifest)));
               end;
               PGP.Clear (Primary);
               PGP.Clear (User_Key);
            end Check_Fresh_Write;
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
               --  Rewrap the share for the new primary after the first block.
               --  Only the still-active original signer may finish this draft.
               Rotated_Upload := True;
               Extra_Address := Original_Key (False);
               pragma Assert (Pinned_Upload /= Proton_Drive.SDK_Ok);
               pragma Assert (Retry /= Proton_Drive.SDK_Ok);
               pragma Assert (Project_Tools.Files.Read_Raw_File (State) = Original);
               pragma Assert (Drafts = 1 and then Sends = 1 and then Commits = 0);
               Extra_Address := Original_Key (True);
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
            Check_Fresh_Write;
            Rotated_Upload := False;
            Extra_Address := Null_Unbounded_String;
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
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                           Destination => Output, Share_ID => "share1", Action => Accounts.Sync_File)
                           = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                           Destination => Output, Share_ID => "share1", Action => Accounts.Sync_File,
                                           Preview => Decision'Access, Preview_Base => Base'Access)
                           = Proton_Drive.SDK_Ok and then Decision = Accounts.Add_Revision and then Base = "r");
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => Remote_Name,
                                           Destination => Output, Share_ID => "share1", Action => Accounts.Sync_File,
                                           Report => Report'Access, Revision_ID => "r", Resume => True)
                           = Proton_Drive.SDK_Ok, To_String (Diagnostic));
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
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "nightly.zip",
                                           Destination => Output, Action => Accounts.Confirm_Upload,
                                           Report => Report'Access) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.Commit_Confirmed, "rev", Resumed => True);
            pragma Assert (Report.Reused_Blocks = 2 and then Report.Uploaded_Blocks = 0);
            pragma Assert (not Report.Checkpoint_Retained);
            pragma Assert (Drafts = 1 and then Commits = 2 and then Reads = 2);
            Mode := Lost_Block_ACK;
            pragma Assert (Sync ("next.zip", True) = Proton_Drive.SDK_HTTP_Failed);
            Check_Report (Accounts.No_Transfer);
            Mode := Resume_Draft;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "next.zip",
                                           Destination => Output, Action => Accounts.Confirm_Upload)
                           /= Proton_Drive.SDK_Ok and then Commits = 2);
            pragma Assert (Pinned_Upload ("next.zip", Inspect => False) = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            Check_Report (Accounts.File_Created, "rev", Resumed => True);
            pragma Assert (Report.Reused_Blocks = 1 and then Report.Uploaded_Blocks = 1);
            pragma Assert (not Report.Checkpoint_Retained);
            pragma Assert (Drafts = 2 and then Commits = 3 and then Reads = 2);
            Mode := Writing;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "nightly.zip",
                                           Destination => Output, Share_ID => "share1", Report => Report'Access,
                                           Action => Accounts.Upload_With_Parents) = Proton_Drive.SDK_Ok,
                           To_String (Diagnostic));
            Check_Report (Accounts.File_Created, "rev");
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
            Mode := Good;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password",
                                           Remote_Path => "offline-folder-hash-key",
                                           Destination => "offline-folder-hash-key/child",
                                           Action => Accounts.Move_Folder)
                           = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password",
                                           Remote_Path => "offline-folder-hash-key", Revision_ID => "folder",
                                           Destination => "renamed.zip", Action => Accounts.Move_Folder)
                           = Proton_Drive.SDK_Ok, To_String (Diagnostic));
            pragma Assert (Move (Accounts.Trash_Empty_Folder, "other") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Move (Accounts.Trash_Empty_Folder, "folder") = Proton_Drive.SDK_Invalid_Config);
            pragma Assert (Trash_Calls = 0);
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
         declare
            IDs : Unbounded_String;
            Info : aliased Accounts.Transfer_Report;
            procedure Collect_ID (ID : String; Folder : Boolean) is
            begin
               pragma Assert (not Folder);
               Append (IDs, ID);
            end Collect_ID;
         begin
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect_ID'Access,
                                           Action => Accounts.List_Trash) = Proton_Drive.SDK_Ok and then IDs = "abc");
            IDs := Null_Unbounded_String;
            Mode := Good;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect_ID'Access,
                                           Action => Accounts.List_Trash_Names) = Proton_Drive.SDK_Ok
                           and then IDs = "abc offline-folder-hash-key", To_String (IDs));
            IDs := Null_Unbounded_String;
            Corrupt := True;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Collect_ID'Access,
                                           Action => Accounts.List_Trash_Names) = Proton_Drive.SDK_Ok
                           and then IDs = "abc");
            Corrupt := False;
            Mode := Trashing;
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "elsewhere",
                                           Action => Accounts.Delete_Trash) = Proton_Drive.SDK_Not_Found);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "abc",
                                           Action => Accounts.Delete_Trash) = Proton_Drive.SDK_Ok
                           and then Trash_Calls = 7);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "tree",
                                           Action => Accounts.Watch_Events, Report => Info'Access)
                           = Proton_Drive.SDK_Ok and then Info.Event_ID = "a1");
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "tree",
                                           Destination => "a1", Action => Accounts.Watch_Events, Report => Info'Access)
                           = Proton_Drive.SDK_Ok and then Info.Event_ID = "b2" and then Info.Changed);
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "tree",
                                           Destination => "b2", Action => Accounts.Watch_Events, Report => Info'Access)
                           = Proton_Drive.SDK_Ok and then Natural (Info.Changes.Length) = 2
                           and then Info.Changes (1).Parent_ID = "folder" and then Info.Changes (1).Link_ID = "abc"
                           and then Info.Changes (2).Created and then Info.Event_ID = "d4");
            pragma Assert (Mock.Bootstrap (Item, Diagnostic, "fixture-password", Remote_Path => "tree",
                                           Destination => "loop",
                                           Action => Accounts.Watch_Events, Report => Info'Access)
                           = Proton_Drive.SDK_Ok and then Info.Changed and then Info.Changes.Is_Empty);
         end;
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
         Node, Unlocked : PGP.Key;
         Data : PGP.Writer.Node_Data;
      begin
         CryptoLib.Random.Initialize_Deterministic (Random, Pattern);
         PGP.Writer.Generate (Random, Key, Key, Node, Data, Use_SHA512 => True);
         pragma Assert (PGP.Open_Token (Key, To_String (Data.Token), Token));
         pragma Assert (PGP.Unlock (To_String (Data.Private_Key), To_String (Token), Unlocked));
         pragma Assert (PGP.Verify (Unlocked, "check", PGP.Writer.Sign (Node, "check")));
         PGP.Clear (Node);
         PGP.Clear (Unlocked);
      end;
      pragma Assert (PGP.Verify (Key, "offline-address-token", Sig_Armor));
      pragma Assert (not PGP.Verify (Key, "changed", Sig_Armor));
      pragma Assert (PGP.Open_Token (Key, Token_Armor, Token));
      pragma Assert (Token = "offline-address-token");
      declare
         Start : constant Positive := Ada.Strings.Fixed.Index (Token_Armor, "wV4D");
         CRC : constant Positive := Ada.Strings.Fixed.Index (Token_Armor, "=w0Wi");
         Hidden : constant String := Token_Armor (1 .. Start - 1) & "wV4DAAAAAAAAAAAS"
           & Token_Armor (Start + 16 .. CRC - 1) & "-----END PGP MESSAGE-----";
      begin
         pragma Assert (PGP.Open_Token (Key, Hidden, Token) and then Token = "offline-address-token");
      end;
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
