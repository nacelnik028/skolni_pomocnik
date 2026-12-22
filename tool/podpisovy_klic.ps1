# Vytvoří stálý podpisový klíč pro Android a nahraje ho do GitHub Secrets.
# Stačí spustit jednou. Klíč ani heslo se nevypisují a do gitu nepatří (.gitignore).
#
# Klíč si zazálohuj (android\app\upload-keystore.jks + android\key.properties):
# bez něj už telefon novou verzi přes starou nenainstaluje.
param([switch]$JenMistne)
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot
$jks = Join-Path $root 'android\app\upload-keystore.jks'
$props = Join-Path $root 'android\key.properties'

if ((Test-Path $jks) -ne (Test-Path $props)) {
  throw 'Existuje jen klíč, nebo jen key.properties. Doplň chybějící soubor ze zálohy.'
}

if (-not (Test-Path $jks)) {
  $keytool = (Get-Command keytool -ErrorAction SilentlyContinue).Source
  if (-not $keytool) { $keytool = 'C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe' }
  if (-not (Test-Path $keytool)) { throw 'Chybí keytool (je součást Javy nebo Android Studia).' }

  $bytes = New-Object byte[] 24
  $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
  $rng.GetBytes($bytes)
  $env:PLANOVAC_KS_PASS = -join ($bytes | ForEach-Object { $_.ToString('x2') })
  try {
    & $keytool -genkeypair -keystore $jks -storetype PKCS12 -keyalg RSA -keysize 3072 -validity 10000 `
      -alias upload -dname 'CN=Skolni planovac' -storepass:env PLANOVAC_KS_PASS -keypass:env PLANOVAC_KS_PASS
    if ($LASTEXITCODE -ne 0) { throw 'keytool selhal.' }
    $text = "storeFile=upload-keystore.jks`nstorePassword=$env:PLANOVAC_KS_PASS`nkeyAlias=upload`nkeyPassword=$env:PLANOVAC_KS_PASS`n"
    [IO.File]::WriteAllText($props, $text)
  } finally {
    Remove-Item Env:\PLANOVAC_KS_PASS -ErrorAction SilentlyContinue
  }
  Write-Host 'Klíč vytvořen.'
} else {
  Write-Host 'Klíč už existuje, použije se.'
}

if ($JenMistne) { return }

$p = @{}
foreach ($l in [IO.File]::ReadAllLines($props)) { $k, $v = $l -split '=', 2; if ($k) { $p[$k] = $v } }
$secrets = [ordered]@{
  ANDROID_KEYSTORE_BASE64   = [Convert]::ToBase64String([IO.File]::ReadAllBytes($jks))
  ANDROID_KEYSTORE_PASSWORD = $p['storePassword']
  ANDROID_KEY_ALIAS         = $p['keyAlias']
  ANDROID_KEY_PASSWORD      = $p['keyPassword']
}
Push-Location $root
try {
  foreach ($name in $secrets.Keys) {
    # Soubor .env na standardní vstup: hodnota není vidět v příkazové řádce
    # a PowerShell k ní nepřidá konec řádku.
    "$name=$($secrets[$name])" | gh secret set -f -
    if ($LASTEXITCODE -ne 0) { throw "Nahrání $name selhalo (přihlas se: gh auth login)." }
  }
} finally { Pop-Location }
Write-Host 'Hotovo. Další vydání (tag v*) už bude podepsané stálým klíčem.'
