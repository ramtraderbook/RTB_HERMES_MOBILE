# RTB Hermes Mobile — create the release signing key (run by the OWNER, once).
#
# Creates %USERPROFILE%\.rtb-signing\rtb-hermes-release.p12 and key.properties with a random
# password that is never printed. The folder is made owner-only (verified) before anything
# is written into it.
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
# Owner-only BEFORE any signing material is written (JD-C-005): replace the whole DACL
# with one FullControl rule for the current user, then read it back.
$me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
Set-Acl -LiteralPath $dir -AclObject $acl
$check = Get-Acl -LiteralPath $dir
$rules = @($check.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
if (-not ($check.AreAccessRulesProtected -and $rules.Count -eq 1 -and $rules[0].IdentityReference -eq $me)) {
  throw "Could not make $dir owner-only; no signing material was written."
}
$bytes = New-Object byte[] 30
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$pw = ([Convert]::ToBase64String($bytes) -replace '[^A-Za-z0-9]', '')
# Password through the environment, not the command line (visible to other processes).
$env:RTB_KS_PW = $pw
try {
  & $keytool -genkeypair -noprompt -storetype PKCS12 -keystore $ks -alias rtb-hermes `
    -keyalg RSA -keysize 4096 -validity 10000 -dname 'CN=RTB Hermes, O=RTB, C=AR' `
    -storepass:env RTB_KS_PW -keypass:env RTB_KS_PW | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "keytool failed ($LASTEXITCODE)" }
} finally { Remove-Item Env:RTB_KS_PW -ErrorAction SilentlyContinue }
$storeFile = $ks -replace '\\', '\\'
@("storeFile=$storeFile", "storePassword=$pw", 'keyAlias=rtb-hermes', "keyPassword=$pw") |
  Set-Content -Path $kp -Encoding ASCII
Remove-Variable pw
Write-Host "OK: signing key created in $dir (password not shown)."
Write-Host "Back up that folder now to a safe place you control."
