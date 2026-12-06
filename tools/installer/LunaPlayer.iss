#define MyAppName "Luna Player"
#define MyAppPublisher "Luna Player"
#define MyAppUrl "https://lunaplayer.xiangwhy.fun/"
#define MyAppExeName "luna_player.exe"

#ifndef MyAppVersion
  #define MyAppVersion "1.1.8"
#endif

#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif

#ifndef RepoRoot
  #define RepoRoot "..\.."
#endif

[Setup]
AppId={{6E469E19-52B7-47CD-93B9-8D30D538704D}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppUrl}
AppSupportURL={#MyAppUrl}
AppUpdatesURL={#MyAppUrl}
DefaultDirName={localappdata}\Programs\LunaPlayer
DefaultGroupName={#MyAppName}
DisableWelcomePage=no
DisableDirPage=no
DisableProgramGroupPage=yes
UsePreviousAppDir=yes
UsePreviousTasks=yes
UsePreviousLanguage=no
ShowLanguageDialog=no
PrivilegesRequired=lowest
OutputDir={#OutputDir}
OutputBaseFilename=LunaPlayer-Setup
SetupIconFile={#RepoRoot}\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern dynamic
WizardImageFile=assets\wizard-large.png
WizardSmallImageFile=assets\wizard-small.png
WizardImageStretch=no
CloseApplications=yes
CloseApplicationsFilter=luna_player.exe
RestartApplications=no
SetupLogging=yes
AllowNoIcons=yes
MinVersion=10.0.17763
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
VersionInfoVersion={#MyAppVersion}.0
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Installer
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}

[Languages]
Name: "chinesesimp"; MessagesFile: "Languages\ChineseSimplified.isl"

[Messages]
SetupWindowTitle=安装 - Luna Player {#MyAppVersion}
WelcomeLabel1=欢迎安装 Luna Player {#MyAppVersion}
WelcomeLabel2=一个现代、轻量的 Windows 视频播放器。%n%n点击“下一步”继续安装。
SelectDirDesc=选择 Luna Player 的安装位置。
SelectDirLabel3=安装程序将在下面选择的文件夹中新建 LunaPlayer 文件夹，并将 Luna Player 安装到该目录。
SelectDirBrowseLabel=点击“下一步”继续。如果要选择其他父文件夹，请点击“浏览”。
FinishedHeadingLabel=Luna Player {#MyAppVersion} 安装完成
FinishedLabelNoIcons=Luna Player {#MyAppVersion} 已成功安装到您的电脑。
FinishedLabel=Luna Player {#MyAppVersion} 已成功安装。您可以通过开始菜单快捷方式启动程序。

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}"

[Code]
const
  UninstallRoot =
    'Software\Microsoft\Windows\CurrentVersion\Uninstall';
  LunaUninstallKey =
    'Software\Microsoft\Windows\CurrentVersion\Uninstall\{6E469E19-52B7-47CD-93B9-8D30D538704D}_is1';

var
  PreviousInstallDetected: Boolean;
  PreviousInstallDir: String;
  PreviousInstallVersion: String;

function TryReadLunaInstall(
  KeyName: String;
  var InstallDir: String;
  var Version: String
): Boolean;
var
  DisplayName: String;
  UninstallString: String;
begin
  Result := False;
  if not RegQueryStringValue(HKCU, KeyName, 'DisplayName', DisplayName) then
    Exit;
  if CompareText(DisplayName, 'Luna Player') <> 0 then
    Exit;

  InstallDir := '';
  Version := '';
  RegQueryStringValue(HKCU, KeyName, 'InstallLocation', InstallDir);
  RegQueryStringValue(HKCU, KeyName, 'DisplayVersion', Version);
  if (InstallDir = '') and
     RegQueryStringValue(HKCU, KeyName, 'UninstallString', UninstallString) then
  begin
    UninstallString := RemoveQuotes(UninstallString);
    InstallDir := ExtractFileDir(UninstallString);
  end;

  Result := (InstallDir <> '') and DirExists(InstallDir);
end;

function TryUseLunaDirectory(
  Directory: String;
  var InstallDir: String;
  var Version: String
): Boolean;
var
  ExecutablePath: String;
  DetectedVersion: String;
begin
  Result := False;
  ExecutablePath := AddBackslash(Directory) + 'luna_player.exe';
  if not FileExists(ExecutablePath) then
    Exit;

  InstallDir := Directory;
  Version := '';
  if GetVersionNumbersString(ExecutablePath, DetectedVersion) then
    Version := DetectedVersion;
  Result := True;
end;

function FindLunaInCommonLocations: Boolean;
var
  DriveIndex: Integer;
  Candidate: String;
begin
  Result := False;

  if TryUseLunaDirectory(
       ExpandConstant('{localappdata}\Programs\LunaPlayer'),
       PreviousInstallDir,
       PreviousInstallVersion
     ) then
  begin
    Result := True;
    Exit;
  end;

  if TryUseLunaDirectory(
       ExpandConstant('{localappdata}\LunaPlayer'),
       PreviousInstallDir,
       PreviousInstallVersion
     ) then
  begin
    Result := True;
    Exit;
  end;

  if TryUseLunaDirectory(
       ExpandConstant('{commonpf}\LunaPlayer'),
       PreviousInstallDir,
       PreviousInstallVersion
     ) then
  begin
    Result := True;
    Exit;
  end;

  if TryUseLunaDirectory(
       ExpandConstant('{commonpf32}\LunaPlayer'),
       PreviousInstallDir,
       PreviousInstallVersion
     ) then
  begin
    Result := True;
    Exit;
  end;

  for DriveIndex := 0 to 25 do
  begin
    Candidate := Chr(Ord('A') + DriveIndex) + ':\LunaPlayer';
    if TryUseLunaDirectory(
         Candidate,
         PreviousInstallDir,
         PreviousInstallVersion
       ) then
    begin
      Result := True;
      Exit;
    end;

    Candidate := Chr(Ord('A') + DriveIndex) + ':\Program Files\LunaPlayer';
    if TryUseLunaDirectory(
         Candidate,
         PreviousInstallDir,
         PreviousInstallVersion
       ) then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

function FindPreviousLunaInstall: Boolean;
var
  Names: TArrayOfString;
  Index: Integer;
  KeyName: String;
  InstallDir: String;
  Version: String;
begin
  Result := False;
  PreviousInstallDir := '';
  PreviousInstallVersion := '';

  if TryReadLunaInstall(
       LunaUninstallKey,
       PreviousInstallDir,
       PreviousInstallVersion
     ) then
  begin
    Result := True;
    Exit;
  end;

  if RegGetSubkeyNames(HKCU, UninstallRoot, Names) then
  begin
    for Index := 0 to GetArrayLength(Names) - 1 do
    begin
      KeyName := UninstallRoot + '\' + Names[Index];
      if TryReadLunaInstall(KeyName, InstallDir, Version) then
      begin
        PreviousInstallDir := InstallDir;
        PreviousInstallVersion := Version;
        Result := True;
        Exit;
      end;
    end;
  end;

  if FindLunaInCommonLocations then
  begin
    Result := True;
    Exit;
  end;
end;

function InitializeSetup: Boolean;
begin
  PreviousInstallDetected := FindPreviousLunaInstall;
  Result := True;
end;

procedure InitializeWizard;
var
  VersionLabel: String;
begin
  if not PreviousInstallDetected then
    Exit;

  VersionLabel := PreviousInstallVersion;
  if VersionLabel = '' then
    VersionLabel := '旧版';
  WizardForm.WelcomeLabel1.Caption := '升级 Luna Player {#MyAppVersion}';
  WizardForm.WelcomeLabel2.Caption :=
    '检测到已安装 Luna Player ' + VersionLabel + '。' + #13#10#13#10 +
    '本次将覆盖安装 Luna Player {#MyAppVersion}，无需先手动卸载旧版。';
end;

function RemoveTrailingSeparator(Value: String): String;
begin
  Result := Value;
  if (Length(Result) > 0) and (Result[Length(Result)] = '\') and
     (Length(Result) <> 3) then
    Delete(Result, Length(Result), 1);
end;

function StripLunaPlayerFolder(Value: String): String;
var
  ParentDir: String;
begin
  ParentDir := RemoveTrailingSeparator(Value);
  if CompareText(ExtractFileName(ParentDir), 'LunaPlayer') = 0 then
    ParentDir := ExtractFileDir(ParentDir);
  Result := ParentDir;
end;

function ResolveLunaPlayerFolder(Value: String): String;
var
  ParentDir: String;
begin
  ParentDir := RemoveTrailingSeparator(Value);
  if CompareText(ExtractFileName(ParentDir), 'LunaPlayer') = 0 then
    Result := ParentDir
  else
    Result := AddBackslash(ParentDir) + 'LunaPlayer';
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpSelectDir then
  begin
    if PreviousInstallDetected and (PreviousInstallDir <> '') then
      WizardForm.DirEdit.Text :=
        StripLunaPlayerFolder(PreviousInstallDir)
    else
      WizardForm.DirEdit.Text := StripLunaPlayerFolder(WizardDirValue);
  end;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if CurPageID = wpSelectDir then
    WizardForm.DirEdit.Text := ResolveLunaPlayerFolder(WizardDirValue);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  WizardForm.DirEdit.Text := ResolveLunaPlayerFolder(WizardDirValue);
end;
