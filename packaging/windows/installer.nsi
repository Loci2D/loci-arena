Unicode True
SetCompressor /SOLID lzma
RequestExecutionLevel user

!include "MUI2.nsh"
!include "FileFunc.nsh"

!ifndef APP_VERSION
  !error "APP_VERSION must be defined"
!endif
!ifndef VI_VERSION
  !error "VI_VERSION must be defined"
!endif
!ifndef STAGE_DIR
  !error "STAGE_DIR must be defined"
!endif
!ifndef ICON_FILE
  !error "ICON_FILE must be defined"
!endif
!ifndef OUT_FILE
  !error "OUT_FILE must be defined"
!endif

Name "Loci Arena ${APP_VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Loci Arena"
InstallDirRegKey HKCU "Software\Loci2D\LociArena" "InstallDir"

!define MUI_ABORTWARNING
!define MUI_ICON "${ICON_FILE}"
!define MUI_UNICON "${ICON_FILE}"

!define MUI_FINISHPAGE_RUN "$INSTDIR\LociArena.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Iniciar Loci Arena"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "PortugueseBR"
!insertmacro MUI_LANGUAGE "English"

VIProductVersion "${VI_VERSION}"
VIAddVersionKey /LANG=${LANG_PORTUGUESEBR} "ProductName" "Loci Arena"
VIAddVersionKey /LANG=${LANG_PORTUGUESEBR} "CompanyName" "Loci2D"
VIAddVersionKey /LANG=${LANG_PORTUGUESEBR} "FileDescription" "Instalador do Loci Arena"
VIAddVersionKey /LANG=${LANG_PORTUGUESEBR} "FileVersion" "${APP_VERSION}"
VIAddVersionKey /LANG=${LANG_PORTUGUESEBR} "ProductVersion" "${APP_VERSION}"

VIAddVersionKey /LANG=${LANG_ENGLISH} "ProductName" "Loci Arena"
VIAddVersionKey /LANG=${LANG_ENGLISH} "CompanyName" "Loci2D"
VIAddVersionKey /LANG=${LANG_ENGLISH} "FileDescription" "Loci Arena Installer"
VIAddVersionKey /LANG=${LANG_ENGLISH} "FileVersion" "${APP_VERSION}"
VIAddVersionKey /LANG=${LANG_ENGLISH} "ProductVersion" "${APP_VERSION}"

Section "Loci Arena" SecMain
  SetOutPath "$INSTDIR"
  File /r "${STAGE_DIR}\*.*"

  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKCU "Software\Loci2D\LociArena" "InstallDir" "$INSTDIR"

  SetOutPath "$INSTDIR"
  CreateDirectory "$SMPROGRAMS\Loci Arena"
  CreateShortcut "$SMPROGRAMS\Loci Arena\Loci Arena.lnk" "$INSTDIR\LociArena.exe" "" "$INSTDIR\loci-arena.ico" 0
  CreateShortcut "$SMPROGRAMS\Loci Arena\Desinstalar Loci Arena.lnk" "$INSTDIR\Uninstall.exe" "" "$INSTDIR\loci-arena.ico" 0
  CreateShortcut "$DESKTOP\Loci Arena.lnk" "$INSTDIR\LociArena.exe" "" "$INSTDIR\loci-arena.ico" 0

  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0

  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena" "DisplayName" "Loci Arena"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena" "Publisher" "Loci2D"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena" "DisplayIcon" "$INSTDIR\loci-arena.ico"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena" "NoRepair" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena" "EstimatedSize" $0
SectionEnd

Section "Uninstall"
  Delete "$DESKTOP\Loci Arena.lnk"
  Delete "$SMPROGRAMS\Loci Arena\Loci Arena.lnk"
  Delete "$SMPROGRAMS\Loci Arena\Desinstalar Loci Arena.lnk"
  RMDir "$SMPROGRAMS\Loci Arena"

  RMDir /r "$INSTDIR"

  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LociArena"
  DeleteRegKey HKCU "Software\Loci2D\LociArena"
  DeleteRegKey /ifempty HKCU "Software\Loci2D"
SectionEnd
