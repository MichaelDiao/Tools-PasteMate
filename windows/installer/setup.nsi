Unicode true
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"

!ifndef APP_EXE
  !error "APP_EXE must point to the built PasteMate.exe"
!endif
!ifndef OUTPUT
  !error "OUTPUT must point to the installer output"
!endif

Name "PasteMate"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\Programs\PasteMate"
InstallDirRegKey HKCU "Software\PasteMate" "InstallPath"
RequestExecutionLevel user
SetCompressor /SOLID lzma
!define MUI_ABORTWARNING
!define MUI_ICON "../assets/pastemate.ico"
!define MUI_UNICON "../assets/pastemate.ico"
!define MUI_FINISHPAGE_RUN "$INSTDIR\PasteMate.exe"
!define MUI_FINISHPAGE_RUN_TEXT "启动 PasteMate"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "此安装包需要 64 位 Windows 11。"
    Abort
  ${EndIf}
  SetShellVarContext current
FunctionEnd

Function StopPasteMate
  FindWindow $0 "PasteMate.History.Window" ""
  ${If} $0 != 0
    SendMessage $0 0x8003 0 0 /TIMEOUT=5000
    Sleep 500
  ${EndIf}
FunctionEnd

Section "PasteMate" SEC_APP
  Call StopPasteMate
  SetOutPath "$INSTDIR"
  File /oname=PasteMate.exe "${APP_EXE}"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateDirectory "$SMPROGRAMS\PasteMate"
  CreateShortCut "$SMPROGRAMS\PasteMate\PasteMate.lnk" "$INSTDIR\PasteMate.exe"
  WriteRegStr HKCU "Software\PasteMate" "InstallPath" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PasteMate" "DisplayName" "PasteMate"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PasteMate" "DisplayVersion" "1.0.0"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PasteMate" "Publisher" "PasteMate"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PasteMate" "DisplayIcon" "$INSTDIR\PasteMate.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PasteMate" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PasteMate" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PasteMate" "NoRepair" 1
SectionEnd

Function un.onInit
  SetShellVarContext current
FunctionEnd

Section "Uninstall"
  FindWindow $0 "PasteMate.History.Window" ""
  ${If} $0 != 0
    SendMessage $0 0x8003 0 0 /TIMEOUT=5000
    Sleep 500
  ${EndIf}
  ReadRegStr $0 HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "PasteMate"
  StrCmp $0 '"$INSTDIR\PasteMate.exe"' 0 +2
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "PasteMate"
  Delete "$SMPROGRAMS\PasteMate\PasteMate.lnk"
  RMDir "$SMPROGRAMS\PasteMate"
  Delete "$INSTDIR\PasteMate.exe"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PasteMate"
  DeleteRegKey HKCU "Software\PasteMate"
SectionEnd
