; Instalador do Claquete para Windows. Instala só para o usuário atual, sem pedir senha de administrador.
#define Nome "Claquete"
[Setup]
AppId={{B1F2A7D4-3C58-4E0B-9A61-7C2D8E94F310}
AppName={#Nome}
AppVersion={#Versao}
AppVerName={#Nome} {#Versao}
AppPublisher=Claquete
AppPublisherURL=https://github.com/romildoolivei6/claquete
DefaultDirName={autopf}\{#Nome}
DefaultGroupName={#Nome}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.18362
OutputDir={#Saida}
OutputBaseFilename=Claquete-{#Versao}-Setup
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Claquete.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
AppMutex=Local\Claquete
[Languages]
Name: "pt"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
[InstallDelete]
Type: filesandordirs; Name: "{app}\motores"
[Files]
Source: "{#Pasta}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
[Icons]
Name: "{autoprograms}\{#Nome}"; Filename: "{app}\Claquete.exe"
Name: "{autodesktop}\{#Nome}"; Filename: "{app}\Claquete.exe"; Tasks: desktopicon
[Run]
Filename: "{app}\Claquete.exe"; Description: "{cm:LaunchProgram,{#Nome}}"; Flags: nowait postinstall skipifsilent
[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "Claquete"; ValueType: none; Flags: uninsdeletevalue dontcreatekey
[Code]
procedure CurUninstallStepChanged(Step: TUninstallStep);
begin
  if (Step = usPostUninstall) and DirExists(ExpandConstant('{localappdata}\Claquete')) and not UninstallSilent then
    if MsgBox('Apagar também seus vídeos, conversas e os modelos de IA baixados?' + #13#10 + 'Isso libera vários GB e não pode ser desfeito.', mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      DelTree(ExpandConstant('{localappdata}\Claquete'), True, True, True);
end;
