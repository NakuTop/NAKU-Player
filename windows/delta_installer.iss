#ifndef DeltaRoot
  #error DeltaRoot must contain the staged Windows delta
#endif
#ifndef OutputDir
  #error OutputDir is required
#endif
#ifndef BaseVersion
  #error BaseVersion is required
#endif
#ifndef AppVersion
  #error AppVersion is required
#endif
#ifndef AppBuild
  #error AppBuild is required
#endif

[Setup]
AppId={{2670CB6A-08AD-4B01-8A9E-AE241ED4B38A}
AppName=NAKU Player
AppVersion={#AppVersion}
VersionInfoVersion={#AppVersion}.{#AppBuild}
AppPublisher=NakuTop
AppPublisherURL=https://github.com/NakuTop/NAKU-Player
DefaultDirName={localappdata}\Programs\NAKU Player
DefaultGroupName=NAKU Player
DisableProgramGroupPage=yes
DisableDirPage=no
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputDir}
OutputBaseFilename=NAKUPlayer-{#AppVersion}-Windows-x64-from-{#BaseVersion}-Delta-Setup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\NAKUPlayer.exe
Compression=lzma2
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
SetupLogging=yes

[Files]
Source: "{#DeltaRoot}\payload\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Run]
Filename: "{app}\NAKUPlayer.exe"; Description: "Launch NAKU Player"; Flags: nowait postinstall skipifsilent

[Code]
procedure VerifyBaseFile(AppDir, Name, Previous, Target: String);
var
  Path, Actual: String;
begin
  Path := AddBackslash(AppDir) + Name;
  if FileExists(Path) then begin
    Actual := Lowercase(GetSHA256OfFile(Path));
    // Accept target files too, so a partial installation can be resumed.
    if (Actual = Previous) or (Actual = Target) then
      Exit;
  end else if Previous = '' then
    Exit;
  RaiseException('Differential update base mismatch at ' + Name);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  AppDir: String;
begin
  AppDir := WizardDirValue;
  try
    #include AddBackslash(DeltaRoot) + "windows_delta_checks.iss"
    Result := '';
  except
    Log(GetExceptionMessage);
    Result := 'This update requires the official NAKU Player {#BaseVersion} installation.' + #13#10 +
      'Confirm the previous installation directory and retry.';
  end;
end;
