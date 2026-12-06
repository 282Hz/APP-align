param([ValidateSet('apk','aab')][string]$Format='apk')
$ErrorActionPreference='Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
function Assert-Exit([string]$Step) { if ($LASTEXITCODE -ne 0) { throw "$Step failed ($LASTEXITCODE)." } }
$buildRoot='C:\develop\APK'
New-Item -ItemType Directory -Force -Path $buildRoot | Out-Null
# Never collide with another APP's Gradle/signing operation.
$lock=$null
$deadline=[DateTime]::UtcNow.AddMinutes(30)
while (!$lock) {
    try { $lock=[IO.File]::Open((Join-Path $buildRoot '.android-build.lock'),'OpenOrCreate','ReadWrite','None') }
    catch [IO.IOException] { if ([DateTime]::UtcNow -gt $deadline) { throw 'Android build is busy.' }; Start-Sleep -Seconds 5 }
}
try {
    if ($env:GITHUB_ACTIONS -eq 'true' -and $env:RUNNER_TEMP) {
        $sdkSource = $env:ANDROID_HOME
        if (!$sdkSource) { $sdkSource = $env:ANDROID_SDK_ROOT }
        if (!$sdkSource) { $sdkSource = 'C:\Users\User\AppData\Local\Android\Sdk' }
        $sdkTarget = Join-Path (Split-Path -Parent $env:RUNNER_TEMP) 'align-android-sdk'
        # Copy SDK contents without inheriting the interactive user's ACLs.
        foreach ($component in @('licenses', 'platform-tools', 'platforms', 'build-tools', 'ndk\28.2.13676358')) {
            $source = Join-Path $sdkSource $component
            if (!(Test-Path -LiteralPath $source -PathType Container)) { continue }
            $target = Join-Path $sdkTarget $component
            & robocopy.exe $source $target /E /COPY:DAT /DCOPY:DA /XJ /R:2 /W:2 /NFL /NDL /NJH /NJS /NP
            if ($LASTEXITCODE -ge 8) { throw "Could not stage Android SDK component $component ($LASTEXITCODE)." }
        }
        if (!(Test-Path -LiteralPath (Join-Path $sdkTarget 'platforms') -PathType Container)) { throw 'No Android SDK platforms were staged.' }
        $env:ANDROID_HOME = $sdkTarget
        $env:ANDROID_SDK_ROOT = $sdkTarget
    }
    if (!$env:JAVA_HOME -and (Test-Path 'C:\Program Files\Android\Android Studio\jbr\bin\java.exe')) { $env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr' }
    if ($env:JAVA_HOME) { $env:PATH="$env:JAVA_HOME\bin;$env:PATH" }
    & dart tool/bootstrap.dart android
    Assert-Exit 'Prepare Android runner'
    & flutter pub get
    Assert-Exit 'Resolve dependencies'
    & flutter analyze --no-fatal-infos
    Assert-Exit 'Analyze'
    & flutter test
    Assert-Exit 'Tests'
    & (Join-Path $PSScriptRoot 'prepare_local_signing.ps1')
    if ($Format -eq 'aab') { & flutter build appbundle --release; $output='build/app/outputs/bundle/release/app-release.aab' }
    else { & flutter build apk --release; $output='build/app/outputs/flutter-apk/app-release.apk' }
    Assert-Exit 'Release build'
    $destination=Join-Path $buildRoot 'APP-align'
    New-Item -ItemType Directory -Force -Path $destination | Out-Null
    if ($Format -eq 'apk') {
        $sdk=$env:ANDROID_HOME
        if (!$sdk) { $sdk=$env:ANDROID_SDK_ROOT }
        if (!$sdk) { $sdk=Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
        $signer=Get-ChildItem (Join-Path $sdk 'build-tools') -Filter apksigner.bat -Recurse -File |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (!$signer) { throw 'Existing Android apksigner was not found.' }
        & $signer.FullName verify --verbose $output
        Assert-Exit 'Verify APK signature'
    } else {
        & jarsigner -verify $output
        Assert-Exit 'Verify AAB signature'
    }
    $extension=if ($Format -eq 'aab') { 'aab' } else { 'apk' }
    $saved=Join-Path $destination ('local-{0}.{1}' -f [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fffffff'),$extension)
    $pending="$saved.partial"
    Copy-Item -LiteralPath $output -Destination $pending
    if ((Get-FileHash $output -Algorithm SHA256).Hash -ne (Get-FileHash $pending -Algorithm SHA256).Hash) { throw 'Build copy verification failed.' }
    Move-Item -LiteralPath $pending -Destination $saved
    Get-ChildItem $destination -File | Where-Object { $_.Name -match "^local-\d{8}-\d{6}-\d{7}\.$extension$" } |
        Sort-Object Name -Descending | Select-Object -Skip 3 | Remove-Item -Force
    Write-Host "Saved verified build: $saved"
} finally { if ($lock) { $lock.Dispose() } }
