#define MyAppName "Luna Player"
#define MyAppPublisher "Luna Player"
#define MyAppUrl "https://lunaplayer.xiangwhy.fun/"
#define MyAppExeName "luna_player.exe"

#ifndef MyAppVersion
  #define MyAppVersion "1.1.2"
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
UsePreviousAppDir=no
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
WelcomeLabel1=欢迎安装 Luna Player
WelcomeLabel2=一个现代、轻量的 Windows 视频播放器。%n%n点击“下一步”继续安装。
SelectDirDesc=选择 Luna Player 的安装位置。
SelectDirLabel3=安装程序将在下面选择的文件夹中新建 LunaPlayer 文件夹，并将 Luna Player 安装到该目录。
SelectDirBrowseLabel=点击“下一步”继续。如果要选择其他父文件夹，请点击“浏览”。
FinishedHeadingLabel=Luna Player 安装完成
FinishedLabelNoIcons=Luna Player 已成功安装到您的电脑。
FinishedLabel=Luna Player 已成功安装。您可以通过开始菜单快捷方式启动程序。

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
    WizardForm.DirEdit.Text := StripLunaPlayerFolder(WizardDirValue);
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
