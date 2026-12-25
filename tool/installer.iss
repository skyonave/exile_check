#ifndef AppVersion
  #error AppVersion required
#endif
[Setup]
AppId=skyonave.exile_check
AppName=Exile Check
AppVersion={#AppVersion}
AppPublisher=skyonave
AppPublisherURL=https://github.com/skyonave/exile_check
DefaultDirName={localappdata}\Programs\Exile Check
DefaultGroupName=Exile Check
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UsePreviousAppDir=yes
CloseApplications=yes
RestartApplications=no
OutputDir=..\build
OutputBaseFilename=exile-check-setup
Compression=lzma2
SolidCompression=yes
UninstallDisplayIcon={app}\exile_check.exe
SetupIconFile=..\windows\runner\resources\app_icon.ico
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Exile Check"; Filename: "{app}\exile_check.exe"; WorkingDir: "{app}"

[Run]
Filename: "{app}\exile_check.exe"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,Exile Check}"; Flags: nowait postinstall skipifsilent
