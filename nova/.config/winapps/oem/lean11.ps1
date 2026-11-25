# Post-install for the lean11 ISO (already stripped: apps, Edge + WebView2, OneDrive, Defender, Windows Update): Word + Excel only.
# Run once by install.bat at first logon. debloat.ps1 is the equivalent for the official ISO.
# Log: C:\OEM\lean11.log, copied to the host as ~/.local/state/winapps/lean11.log.
$ErrorActionPreference = 'Continue'
$Log = 'C:\OEM\lean11.log'
function Step($msg) { Write-Output "`n=== $(Get-Date -Format 'HH:mm:ss') $msg" }
function Reg($path, $name, $value, $type = 'DWord') {
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    New-ItemProperty -Path $path -Name $name -Value $value -PropertyType $type -Force | Out-Null
}
Start-Transcript -Path $Log -Append | Out-Null

# No WebView2 on purpose: its installer brings back Edge Update, which reinstalls the Edge browser.
# So Office's WebView2 dialogs (sign-in, add-ins) show as a blank white box.

Step 'Office (Word + Excel) via Office Deployment Tool'
$odt = 'C:\OEM\odt-setup.exe'
Invoke-WebRequest 'https://officecdn.microsoft.com/pr/wsus/setup.exe' -OutFile $odt -UseBasicParsing
$proc = Start-Process $odt -ArgumentList '/configure C:\OEM\office.xml' -Wait -PassThru
"ODT exit code: $($proc.ExitCode)"
"EXCEL.EXE: $(Test-Path "$env:ProgramFiles\Microsoft Office\root\Office16\EXCEL.EXE")"
"WINWORD.EXE: $(Test-Path "$env:ProgramFiles\Microsoft Office\root\Office16\WINWORD.EXE")"
# Setting any privacy policy suppresses Office's first-run privacy dialog; also skip the first-run opt-in.
$op = 'HKCU:\Software\Policies\Microsoft\Office\16.0\Common'
Reg "$op\General" 'ShownFirstRunOptin' 1
Reg "$op\Privacy" 'SendTelemetry' 3
Reg "$op\Privacy" 'ControllerConnectedServicesEnabled' 2
Reg "$op\Privacy" 'DownloadContentDisabled' 2
Reg "$op\Privacy" 'UserContentDisabled' 2

Step 'Leftovers lean11 keeps (files gone, entries still in Installed apps and Startup apps)'
# OneDrive files are deleted, but its first-run Run value still shows as a startup app for every new user.
Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' OneDriveSetup -ErrorAction SilentlyContinue
reg load HKU\DefUser C:\Users\Default\NTUSER.DAT
reg delete 'HKU\DefUser\Software\Microsoft\Windows\CurrentVersion\Run' /v OneDriveSetup /f
[gc]::Collect(); reg unload HKU\DefUser
'Microsoft Edge', 'Microsoft Edge Update', 'Microsoft EdgeWebView' | ForEach-Object {
    Remove-Item "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\$_" -Recurse -ErrorAction SilentlyContinue }
sc.exe delete edgeupdate; sc.exe delete edgeupdatem

Step 'Autologon off'
# Autologon leaves a console desktop session running: it holds RAM, and RemoteApp then fails
# with LOGON_FAILED_OTHER. Setup is finished, so turn it off; WinApps logs on over RDP.
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' AutoAdminLogon '0'

Step 'Done'
Stop-Transcript | Out-Null
Copy-Item $Log '\\host.lan\Data\.local\state\winapps\lean11.log' -Force -ErrorAction SilentlyContinue
