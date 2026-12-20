; ============================================================================
; BaiduPCS Windows installer (Inno Setup 6).
;
; Reproducible build:
;   cd app
;   powershell -ExecutionPolicy Bypass -File installer\build_installer.ps1
; or compile manually after `flutter build windows --release`:
;   ISCC.exe /DMyAppVersion=1.0.0 installer\baidupcs.iss
;
; Output: app\build\installer\BaiduPCS-Setup-<version>.exe (ignored by git via
; /build/ in app/.gitignore). The script was compiled and its silent
; install/uninstall path verified on Windows on 2026-12-18 with Inno Setup
; 6.7.3 (see app/README.md "Windows 安装包"); do not commit the build output.
;
; Install layout (per-user by default, no administrator rights needed):
;   {autopf}\BaiduPCS\baidupcs_app.exe  (+ plugin DLLs, pcs_bridge.dll, data\)
; The app itself writes only:
;   %APPDATA%\com.baidupcs\BaiduPCS\*.json  (UI prefs + window placement)
;   HKCU\Software\Microsoft\Windows\CurrentVersion\Run  value "BaiduPCS"
; when "Launch at startup" is enabled in Settings → Desktop. The uninstaller
; removes that startup value; user preferences under %APPDATA% are kept.
; ============================================================================

#ifndef MyAppVersion
  #define MyAppVersion "1.0.0"
#endif
#ifndef ReleaseDir
  ; Output of `flutter build windows --release` (x64 runner).
  #define ReleaseDir "..\build\windows\x64\runner\Release"
#endif

#define MyAppName "BaiduPCS"
#define MyAppPublisher "BaiduPCS-Rust"
#define MyAppExeName "baidupcs_app.exe"

[Setup]
AppId={{7E1E5E2B-5A0D-4D5E-9B7E-2B7A6C3F1D42}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
VersionInfoVersion={#MyAppVersion}
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription=BaiduPCS Setup
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\build\installer
OutputBaseFilename=BaiduPCS-Setup-{#MyAppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName} {#MyAppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Per-user install by default; the user may still choose all-users in the
; dialog (elevation is only requested then).
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#ReleaseDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
; All runner/plugin DLLs (window_manager, tray_manager, desktop_drop,
; windows_single_instance, url_launcher, screen_retriever, flutter_windows,
; pcs_bridge.dll, ...).
Source: "{#ReleaseDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
; Flutter assets (including assets\tray.ico used by the tray icon), AOT data
; and the ICU data.
Source: "{#ReleaseDir}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
; Stop a running instance before files are removed. A normal close only hides
; to the tray while "close to tray" is on, so terminate the process.
Filename: "{cmd}"; Parameters: "/C taskkill /IM {#MyAppExeName} /F >NUL 2>&1"; Flags: runhidden; RunOnceId: "StopBaiduPCS"

[UninstallDelete]
Type: filesandordirs; Name: "{app}\data"
; WinToast/local_notifier creates this per-user AUMID shortcut on the first
; desktop notification (at runtime, not at install time). Remove it on uninstall.
Type: files; Name: "{userprograms}\BaiduPCS.lnk"

[Code]
// Clean up the current-user startup entry the app creates when
// "Launch at startup" was enabled. (User preferences under %APPDATA% are
// intentionally left in place; remove them manually for a full reset.)
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
  begin
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'BaiduPCS');
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'BaiduPCS');
  end;
end;
