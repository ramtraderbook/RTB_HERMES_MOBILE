# RTB Hermes Mobile — create the release signing key (run by the OWNER, once).
#
# Creates %USERPROFILE%\.rtb-signing\rtb-hermes-release.p12 and key.properties with a random
# password that is never printed. The folder is restricted to the current user.
# Back up the WHOLE folder to a safe place you control: losing it means future APKs cannot
# update the installed app. Never commit it, never paste its contents into a chat.
#
# Usage (PowerShell, from the repo root):
#   powershell -ExecutionPolicy Bypass -File tool\rtb\create-signing-key.ps1
# Then builds use:  RTB_KEY_PROPERTIES=%USERPROFILE%\.rtb-signing\key.properties
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$keytool = Join-Path $repo '.toolchain\jdk\bin\keytool.exe'
if (-not (Test-Path $keytool)) { throw "keytool not found at $keytool (run tool/rtb/install-toolchain.sh first)" }
$dir = Join-Path $env:USERPROFILE '.rtb-signing'
$ks = Join-Path $dir 'rtb-hermes-release.p12'
$kp = Join-Path $dir 'key.properties'
if ((Test-Path $ks) -or (Test-Path $kp)) { throw "Signing material already exists in $dir; refusing to overwrite." }
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$bytes = New-Object byte[] 30
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$pw = ([Convert]::ToBase64String($bytes) -replace '[^A-Za-z0-9]', '')
& $keytool -genkeypair -noprompt -storetype PKCS12 -keystore $ks -alias rtb-hermes `
  -keyalg RSA -keysize 4096 -validity 10000 -dname 'CN=RTB Hermes, O=RTB, C=AR' `
  -storepass $pw -keypass $pw | Out-Null
if ($LASTEXITCODE -ne 0) { throw "keytool failed ($LASTEXITCODE)" }
$storeFile = $ks -replace '\\', '\\'
@("storeFile=$storeFile", "storePassword=$pw", 'keyAlias=rtb-hermes', "keyPassword=$pw") |
  Set-Content -Path $kp -Encoding ASCII
Remove-Variable pw
icacls $dir /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)F" | Out-Null
Write-Host "OK: signing key created in $dir (password not shown)."
Write-Host "Back up that folder now to a safe place you control."
