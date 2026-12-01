; DsPlayer Pro Windows 安装包脚本（Inno Setup 6）
; Pro 独立 AppId/安装目录/exe 名：与 1.0 公开版可并存安装、互不覆盖。
; （1.0 的 AppId 字面量不是合法 GUID，本脚本为新产品线改用合法 GUID。）
#define MyAppName "DsPlayer Pro"
#define MyAppVersion "2.0.0"
#define MyAppExeName "ds_player_pro.exe"

[Setup]
AppId={{3F2B7C41-9A6D-4E58-B0C3-7D5E1A8F2C60}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
OutputDir=dist
OutputBaseFilename=DsPlayerPro-{#MyAppVersion}-setup
Compression=lzma2/max
SolidCompression=yes
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
WizardStyle=modern
UninstallDisplayIcon={app}\{#MyAppExeName}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务："

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "运行 {#MyAppName}"; Flags: nowait postinstall skipifsilent
