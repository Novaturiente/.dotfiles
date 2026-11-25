# Strip Windows 11 down to what WinApps (RDP RemoteApp) and Office (Word + Excel) need.
# Run once by install.bat at first logon, as an elevated admin. Modelled on tiny11builder's removals,
# but done online because dockur installs from the stock ISO.
# Log: C:\OEM\debloat.log, copied to the host as ~/.local/state/winapps/debloat.log.
param([switch]$Verify)

$ErrorActionPreference = 'Continue'
$Log = 'C:\OEM\debloat.log'
$HostLog = '\\host.lan\Data\.local\state\winapps\debloat.log'

function Step($msg) { Write-Output "`n=== $(Get-Date -Format 'HH:mm:ss') $msg" }
function SyncLog { Copy-Item $Log $HostLog -Force -ErrorAction SilentlyContinue }
function Reg($path, $name, $value, $type = 'DWord') {
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    New-ItemProperty -Path $path -Name $name -Value $value -PropertyType $type -Force | Out-Null
}

Start-Transcript -Path $Log -Append | Out-Null

if ($Verify) {
    # Runs once at the autologon after the Safe Mode pass (RunOnce set by defender-off.cmd).
    # Disk cleanup lives here: ResetBase fails with 0x800f0806 while the removals above still await a reboot.
    Step 'Disk cleanup'
    dism.exe /Online /Set-ReservedStorageState /State:Disabled /NoRestart
    # Answer DISM's 'restart now? (Y/N)' prompt, which otherwise blocks here.
    'n' | dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase
    # TRIM so the host's sparse data.img gives the freed space back.
    Optimize-Volume -DriveLetter C -ReTrim
    Step 'Verify'
    Get-Service WinDefend, WdNisSvc, Sense, TermService, sppsvc, ClickToRunSvc, wuauserv -ErrorAction SilentlyContinue |
        Format-Table Name, Status, StartType -AutoSize | Out-String -Width 200
    "MsMpEng running: $([bool](Get-Process MsMpEng -ErrorAction SilentlyContinue))"
    "EXCEL.EXE: $(Test-Path "$env:ProgramFiles\Microsoft Office\root\Office16\EXCEL.EXE")"
    "WINWORD.EXE: $(Test-Path "$env:ProgramFiles\Microsoft Office\root\Office16\WINWORD.EXE")"
    "Appx packages left: $((Get-AppxPackage -AllUsers | Where-Object { -not $_.IsFramework }).Count)"
    "Processes: $((Get-Process).Count)"
    $os = Get-CimInstance Win32_OperatingSystem
    "RAM used: $([math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1MB, 2)) GB of $([math]::Round($os.TotalVisibleMemorySize / 1MB, 2)) GB"
    $c = Get-PSDrive C
    "C: used: $([math]::Round($c.Used / 1GB, 2)) GB"
    # Autologon leaves a console desktop session running: it holds RAM, and RemoteApp then fails
    # with LOGON_FAILED_OTHER. Setup is finished, so turn it off; WinApps logs on over RDP.
    Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' AutoAdminLogon '0'
    Step 'Done'
    Stop-Transcript | Out-Null
    SyncLog
    exit 0
}

Step 'Store apps'
# Keep only what Office sign-in, Notepad and the shell need; frameworks and non-removable system apps are skipped.
$keep = 'Notepad|AAD\.BrokerPlugin|AccountsControl|SecHealthUI|immersivecontrolpanel|ShellExperienceHost|StartMenuExperienceHost|Client\.(CBS|Core|FileExp)|LanguageExperiencePack'
Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -notmatch $keep } | ForEach-Object {
    Write-Output "provisioned: $($_.DisplayName)"
    Remove-AppxProvisionedPackage -Online -AllUsers -PackageName $_.PackageName | Out-Null
}
Get-AppxPackage -AllUsers | Where-Object { -not $_.IsFramework -and -not $_.NonRemovable -and $_.Name -notmatch $keep } | ForEach-Object {
    Write-Output "installed: $($_.Name)"
    Remove-AppxPackage -AllUsers -Package $_.PackageFullName -ErrorAction SilentlyContinue
}
SyncLog

Step 'Edge browser (WebView2 runtime kept for Office)'
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force
foreach ($d in 'Edge', 'EdgeCore') { Remove-Item "${env:ProgramFiles(x86)}\Microsoft\$d" -Recurse -Force -ErrorAction SilentlyContinue }
Remove-Item "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk", "$env:PUBLIC\Desktop\Microsoft Edge.lnk", "$env:USERPROFILE\Desktop\Microsoft Edge.lnk" -Force -ErrorAction SilentlyContinue
Remove-Item 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge' -Recurse -Force -ErrorAction SilentlyContinue
# EdgeUpdate stays so it keeps WebView2 patched; this stops it reinstalling the browser.
Reg 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate' 'Install{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}' 0
Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0
Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0

Step 'OneDrive'
Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force
if (Test-Path "$env:SystemRoot\System32\OneDriveSetup.exe") {
    Start-Process "$env:SystemRoot\System32\OneDriveSetup.exe" -ArgumentList '/uninstall' -Wait
    Remove-Item "$env:SystemRoot\System32\OneDriveSetup.exe" -Force -ErrorAction SilentlyContinue
}
Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name OneDrive, OneDriveSetup -ErrorAction SilentlyContinue
reg.exe load HKU\DefaultUser C:\Users\Default\NTUSER.DAT | Out-Null
reg.exe delete 'HKU\DefaultUser\Software\Microsoft\Windows\CurrentVersion\Run' /v OneDriveSetup /f 2>$null
reg.exe unload HKU\DefaultUser | Out-Null
SyncLog

Step 'Windows capabilities'
$capabilities = '^(App\.StepsRecorder|App\.Support\.QuickAssist|Browser\.InternetExplorer|Hello\.Face|Language\.(Handwriting|OCR|Speech|TextToSpeech)|MathRecognizer|Media\.WindowsMediaPlayer|Microsoft\.Wallpapers\.Extended|Microsoft\.Windows\.(WordPad|MSPaint|PowerShell\.ISE)|OneCoreUAP\.OneSync|Print\.Fax\.Scan)'
Get-WindowsCapability -Online | Where-Object { $_.State -eq 'Installed' -and $_.Name -match $capabilities } | ForEach-Object {
    Write-Output "capability: $($_.Name)"
    Remove-WindowsCapability -Online -Name $_.Name | Out-Null
}

Step 'Optional features'
$features = 'Recall', 'MediaPlayback', 'WorkFolders-Client', 'Printing-XPSServices-Features', 'MicrosoftWindowsPowerShellV2Root', 'MicrosoftWindowsPowerShellV2'
Get-WindowsOptionalFeature -Online | Where-Object { $_.State -eq 'Enabled' -and $features -contains $_.FeatureName } | ForEach-Object {
    Write-Output "feature: $($_.FeatureName)"
    Disable-WindowsOptionalFeature -Online -FeatureName $_.FeatureName -NoRestart | Out-Null
}
SyncLog

Step 'Services'
# Kept on purpose: TermService/UmRdpService/SessionEnv (RDP), sppsvc (licensing), ClickToRunSvc (Office),
# wuauserv/UsoSvc/BITS (security updates), Spooler (Excel page layout needs a printer), W32Time (TimeSync.ps1).
$services = 'DiagTrack', 'dmwappushservice', 'SysMain', 'WSearch', 'MapsBroker', 'lfsvc', 'RetailDemo', 'WerSvc',
    'XblAuthManager', 'XblGameSave', 'XboxNetApiSvc', 'XboxGipSvc', 'Fax', 'PhoneSvc', 'WbioSrvc', 'wisvc', 'PcaSvc',
    'DPS', 'WdiServiceHost', 'WdiSystemHost', 'diagsvc', 'TrkWks', 'icssvc', 'SharedAccess', 'WpcMonSvc', 'stisvc', 'SEMgrSvc'
foreach ($s in $services) {
    if (Get-Service $s -ErrorAction SilentlyContinue) {
        Stop-Service $s -Force -ErrorAction SilentlyContinue
        Set-Service $s -StartupType Disabled -ErrorAction SilentlyContinue
        Write-Output "service: $s -> $((Get-Service $s).StartType)"
    }
}

Step 'Scheduled tasks'
$taskPaths = '\Microsoft\Windows\Application Experience\', '\Microsoft\Windows\Customer Experience Improvement Program\',
    '\Microsoft\Windows\Feedback\Siuf\', '\Microsoft\Windows\Windows Error Reporting\', '\Microsoft\Windows\Maps\',
    '\Microsoft\Windows\DiskDiagnostic\', '\Microsoft\Windows\CloudExperienceHost\', '\Microsoft\Windows\Flighting\',
    '\Microsoft\Windows\Windows Defender\', '\Microsoft\Windows\WindowsAI\', '\Microsoft\XblGameSave\', '\Microsoft\Windows\Chkdsk\'
Get-ScheduledTask | Where-Object { $taskPaths -contains $_.TaskPath -and $_.State -ne 'Disabled' } | ForEach-Object {
    Disable-ScheduledTask -TaskPath $_.TaskPath -TaskName $_.TaskName -ErrorAction SilentlyContinue | Out-Null
    Write-Output "task: $($_.TaskPath)$($_.TaskName)"
}
SyncLog

Step 'Registry (tiny11 tweaks)'
$p = 'HKLM:\SOFTWARE\Policies\Microsoft'
Reg "$p\Windows\DataCollection" 'AllowTelemetry' 0
Reg "$p\Windows\WindowsCopilot" 'TurnOffWindowsCopilot' 1
Reg "$p\Windows\WindowsAI" 'DisableAIDataAnalysis' 1
Reg "$p\Windows\Windows Chat" 'ChatIcon' 3
Reg "$p\Teams" 'DisableInstallation' 1
Reg "$p\Windows\OneDrive" 'DisableFileSyncNGSC' 1
Reg "$p\Windows\Explorer" 'DisableSearchBoxSuggestions' 1
Reg "$p\Windows\Windows Search" 'AllowCortana' 0
Reg "$p\Windows\AdvertisingInfo" 'DisabledByGroupPolicy' 1
Reg "$p\Windows\System" 'EnableActivityFeed' 0
Reg "$p\Windows\System" 'PublishUserActivities' 0
Reg "$p\PushToInstall" 'DisablePushToInstall' 1
Reg "$p\MRT" 'DontOfferThroughWUAU' 1
Reg "$p\Windows\Windows Error Reporting" 'Disabled' 1
Reg "$p\SQMClient\Windows" 'CEIPEnable' 0
Reg "$p\Windows\DeliveryOptimization" 'DODownloadMode' 0
Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker' 'PreventDeviceEncryption' 1
Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0
Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 0
Reg 'HKCU:\Software\Microsoft\InputPersonalization' 'RestrictImplicitInkCollection' 1
Reg 'HKCU:\Software\Microsoft\InputPersonalization' 'RestrictImplicitTextCollection' 1

Step 'Windows Update: monthly cumulative (security) updates only'
# Windows 11 has no security-only channel: allow monthly quality updates, block feature upgrades,
# drivers and previews, never reboot while logged on. Undo dockur's pause of quality updates until 2035.
$wu = "$p\Windows\WindowsUpdate"
$release = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').DisplayVersion
Reg $wu 'TargetReleaseVersion' 1
Reg $wu 'ProductVersion' 'Windows 11' 'String'
Reg $wu 'TargetReleaseVersionInfo' $release 'String'
Reg $wu 'DeferFeatureUpdates' 1
Reg $wu 'DeferFeatureUpdatesPeriodInDays' 365
Reg $wu 'ExcludeWUDriversInQualityUpdate' 1
Reg $wu 'SetAllowOptionalContent' 0
Reg "$wu\AU" 'NoAutoUpdate' 0
Reg "$wu\AU" 'AUOptions' 4
Reg "$wu\AU" 'NoAutoRebootWithLoggedOnUsers' 1
Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction SilentlyContinue -Name `
    PauseQualityUpdatesStartTime, PauseQualityUpdatesEndTime, PauseUpdatesStartTime, PauseUpdatesExpiryTime
Write-Output "pinned to Windows 11 $release"
SyncLog

Step 'Office (Word + Excel) via Office Deployment Tool'
$odt = 'C:\OEM\odt-setup.exe'
Invoke-WebRequest 'https://officecdn.microsoft.com/pr/wsus/setup.exe' -OutFile $odt -UseBasicParsing
$proc = Start-Process $odt -ArgumentList '/configure C:\OEM\office.xml' -Wait -PassThru
Write-Output "ODT exit code: $($proc.ExitCode)"
Write-Output "EXCEL.EXE present: $(Test-Path "$env:ProgramFiles\Microsoft Office\root\Office16\EXCEL.EXE")"
# The VM has no GPU: without this, WebView2 dialogs (Office sign-in) render as a blank white box.
[Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', '--disable-gpu', 'Machine')
# Setting any privacy policy suppresses Office's first-run privacy dialog; also skip the first-run opt-in.
$op = 'HKCU:\Software\Policies\Microsoft\Office\16.0\Common'
Reg "$op\General" 'ShownFirstRunOptin' 1
Reg "$op\Privacy" 'SendTelemetry' 3
Reg "$op\Privacy" 'ControllerConnectedServicesEnabled' 2
Reg "$op\Privacy" 'DownloadContentDisabled' 2
Reg "$op\Privacy" 'UserContentDisabled' 2
SyncLog

Step 'Defender: disable from Safe Mode (Tamper Protection blocks it in a normal boot)'
@'
@echo off
bcdedit /deletevalue {current} safeboot
echo === Safe Mode pass >> C:\OEM\debloat.log
for %%s in (WinDefend WdNisSvc WdNisDrv WdFilter WdBoot Sense) do reg add HKLM\SYSTEM\CurrentControlSet\Services\%%s /v Start /t REG_DWORD /d 4 /f >> C:\OEM\debloat.log 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" /v DefaultPassword /f
reg add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce /v DebloatVerify /t REG_SZ /d "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\OEM\debloat.ps1 -Verify" /f
shutdown /r /t 5
'@ | Set-Content C:\OEM\defender-off.cmd -Encoding ASCII
Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' 'DisableAntiSpyware' 1
# The '*' prefix makes RunOnce run in Safe Mode too.
Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce' '*DefenderOff' 'cmd.exe /c C:\OEM\defender-off.cmd' 'String'
# Safe Mode skipped dockur's autologon (tested); with a plain-text DefaultPassword it logs on by itself.
# Read from the host's windows.env; defender-off.cmd deletes it again in Safe Mode.
$wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$pw = (Select-String -Path '\\host.lan\Data\.local\state\winapps\windows.env' -Pattern '^PASSWORD=(.*)$').Matches[0].Groups[1].Value.Trim('"')
Reg $wl 'AutoAdminLogon' '1' 'String'
Reg $wl 'DefaultUserName' $env:USERNAME 'String'
Reg $wl 'DefaultPassword' $pw 'String'
bcdedit.exe /set '{current}' safeboot minimal
Step 'Rebooting into Safe Mode'
Stop-Transcript | Out-Null
SyncLog
Restart-Computer -Force
