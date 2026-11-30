$ErrorActionPreference='Stop'
$properties=Join-Path (Split-Path -Parent $PSScriptRoot) 'android\key.properties'
if (Test-Path -LiteralPath $properties) { return }
$existingBundle='C:\ProgramData\282Hz-Build\signing\APP-align\bundle.txt'
if (Test-Path -LiteralPath $existingBundle) {
    throw 'An APP-align signing bundle already exists. Use the existing PC build setup to restore android/key.properties; a replacement key will not be created.'
}
$keyRoot=Join-Path $env:LOCALAPPDATA '282Hz\signing\APP-align'
$metadata=Join-Path $keyRoot 'identity.json'
$key=Join-Path $keyRoot 'align-release.jks'
New-Item -ItemType Directory -Force -Path $keyRoot | Out-Null
if (Test-Path -LiteralPath $metadata) {
    $identity=Get-Content -LiteralPath $metadata -Raw | ConvertFrom-Json
    if (!(Test-Path -LiteralPath $key)) { throw 'Permanent signing key is missing; refusing to replace it.' }
} else {
    if (Test-Path -LiteralPath $key) { throw 'A signing key already exists without its metadata. Restore the metadata; refusing to replace it.' }
    $random=New-Object byte[] 32
    $generator=[Security.Cryptography.RandomNumberGenerator]::Create()
    try { $generator.GetBytes($random) } finally { $generator.Dispose() }
    $password=[Convert]::ToBase64String($random)
    $env:ALIGN_STORE_PASSWORD=$password
    try {
        & keytool -genkeypair -alias align -keyalg RSA -keysize 3072 -validity 10000 -keystore $key -storetype JKS -storepass:env ALIGN_STORE_PASSWORD -keypass:env ALIGN_STORE_PASSWORD -dname 'CN=Align Notes, O=282Hz, C=KR' -noprompt
        if ($LASTEXITCODE -ne 0) { throw 'Creating the permanent local signing key failed.' }
        $identity=@{ keyAlias='align'; storePassword=$password; keyPassword=$password }
        $identity | ConvertTo-Json | Set-Content -LiteralPath $metadata -Encoding UTF8
    } finally { Remove-Item Env:ALIGN_STORE_PASSWORD -ErrorAction SilentlyContinue }
}
$keyPath=$key.Replace('\','/')
@("storeFile=$keyPath","storePassword=$($identity.storePassword)","keyAlias=$($identity.keyAlias)","keyPassword=$($identity.keyPassword)") | Set-Content -LiteralPath $properties -Encoding ASCII
Write-Host 'Using permanent local APP-align signing. Keep a private backup of the key and identity metadata.'
