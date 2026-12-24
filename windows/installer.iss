; Makes the Windows installer. No admin rights are needed.
#ifndef Version
  #define Version "0.0.0"
#endif
[Setup]
AppId={{6E2A6B0D-6F0B-4E0C-9C57-5B1E8E2F6A10}
AppName=yfgo
AppVersion={#Version}
AppPublisher=yfgo
AppPublisherURL=https://github.com/qa-p1/yfgo
DefaultDirName={localappdata}\Programs\yfgo
DefaultGroupName=yfgo
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\yfgo.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ChangesAssociations=yes
CloseApplications=yes
[Tasks]
Name: desktop; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked
[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
[Icons]
Name: "{group}\yfgo"; Filename: "{app}\yfgo.exe"
Name: "{autodesktop}\yfgo"; Filename: "{app}\yfgo.exe"; Tasks: desktop
[Registry]
Root: HKCU; Subkey: "Software\Classes\yfgo"; ValueType: string; ValueData: "URL:yfgo"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\yfgo"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\yfgo\shell\open\command"; ValueType: string; ValueData: """{app}\yfgo.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\geo"; ValueType: string; ValueData: "URL:geo"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\geo"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\geo\shell\open\command"; ValueType: string; ValueData: """{app}\yfgo.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\.gpx\OpenWithProgids"; ValueType: string; ValueName: "yfgo.track"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.kml\OpenWithProgids"; ValueType: string; ValueName: "yfgo.track"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.kmz\OpenWithProgids"; ValueType: string; ValueName: "yfgo.track"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.geojson\OpenWithProgids"; ValueType: string; ValueName: "yfgo.track"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.tcx\OpenWithProgids"; ValueType: string; ValueName: "yfgo.track"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.fit\OpenWithProgids"; ValueType: string; ValueName: "yfgo.track"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\yfgo.track"; ValueType: string; ValueData: "Tracks and places"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\yfgo.track\shell\open\command"; ValueType: string; ValueData: """{app}\yfgo.exe"" ""%1"""
[Run]
Filename: "{app}\yfgo.exe"; Description: "{cm:LaunchProgram,yfgo}"; Flags: nowait postinstall skipifsilent
