; ShowBo installer for Windows (Inno Setup 6). Build: ISCC.exe windows\installer\showbo.iss
; Per-user install: no administrator prompt, Start menu entry, optional desktop shortcut, uninstall from Settings > Apps.
; Run `flutter build windows --release` first; the version below must match pubspec.yaml.

#define AppVersion "0.7.0"
#define Build "..\..\build\windows\x64\runner\Release"
#define Crt "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Redist\MSVC\14.44.35112\x64\Microsoft.VC143.CRT"

[Setup]
AppId={{6F1B2C4E-8A3D-4E5F-9B7A-2C1D0E3F4A5B}
AppName=ShowBo
AppVersion={#AppVersion}
AppVerName=ShowBo {#AppVersion}
AppPublisher=SuBHo
AppCopyright=Copyright (C) 2026 SuBHo
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\ShowBo
DefaultGroupName=ShowBo
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\ShowBo.exe
UninstallDisplayName=ShowBo Video Player
WizardStyle=modern
Compression=lzma2/ultra64
SolidCompression=yes
CloseApplications=yes
OutputDir=..\..\build\installer
OutputBaseFilename=ShowBo-{#AppVersion}-Setup

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "{#Build}\showbo.exe"; DestDir: "{app}"; DestName: "ShowBo.exe"; Flags: ignoreversion
Source: "{#Build}\*"; Excludes: "showbo.exe"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; Microsoft's C++ runtime, shipped next to the app as Microsoft allows, so it starts on PCs without it.
Source: "{#Crt}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Crt}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Crt}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\ShowBo"; Filename: "{app}\ShowBo.exe"
Name: "{autodesktop}\ShowBo"; Filename: "{app}\ShowBo.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\ShowBo.exe"; Description: "Open ShowBo now"; Flags: nowait postinstall skipifsilent

; Settings in AppData\Roaming\ShowBo are kept on uninstall, so a reinstall picks up where you left off.
; The user's own videos and music are never touched.
