# One-shot release build: prepare sqlite3 prebuilt assets for the target ABI(s),
# then `flutter build apk --release --split-per-abi --obfuscate --split-debug-info=symbols`.
#
# Default: build split APKs for all ABIs Flutter supports (arm64-v8a, armeabi-v7a, x86_64).
# Flutter only reads the libsqlite3.arm64.android.so / libsqlite3.arm.android.so files
# that exist, so x86_64 has no sqlite3 native library in third_party/ yet.
# -SingleArm64: build only the arm64-v8a APK via `--target-platform android-arm64`
# without `--split-per-abi` (one app-release.apk, ~20 MB, for real devices).
# Options:
#   -SingleArm64    build a single arm64-v8a APK (adds --target-platform android-arm64, drops --split-per-abi)
#   -NoObfuscate    skip --obfuscate / --split-debug-info (also skips the symbolication note)
#   -DartDefines    extra --dart-define arguments passed through to `flutter build`
#   -NoPrepare      skip tool/prepare_sqlite_assets.ps1 (debugging the script itself)
param(
    [switch]$SingleArm64,
    [switch]$NoObfuscate,
    [switch]$NoPrepare,
    [string[]]$DartDefines = @()
)

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root

$exitCode = 0
if (-not $NoPrepare) {
    # arm64 + arm libraries are only ~2 MB each; copy all that third_party/ has,
    # without the Windows test dll.
    $prepScript = Join-Path $PSScriptRoot 'prepare_sqlite_assets.ps1'
    & $prepScript -Abis @('arm64-v8a', 'armeabi-v7a') -NoWindowsDll -Clean
    if (-not $?) { $exitCode = 1 }
}

if ($exitCode -eq 0) {
    $flutterArgs = @('build', 'apk', '--release')
    if ($SingleArm64) {
        $flutterArgs += @('--target-platform', 'android-arm64')
    } else {
        $flutterArgs += '--split-per-abi'
    }
    if (-not $NoObfuscate) {
        $flutterArgs += @('--obfuscate', '--split-debug-info=symbols')
    }
    foreach ($define in $DartDefines) {
        if ($define) { $flutterArgs += @('--dart-define', $define) }
    }

    Write-Host "> flutter $($flutterArgs -join ' ')"
    & flutter @flutterArgs
    if ($LASTEXITCODE -ne 0) { $exitCode = $LASTEXITCODE }
}

if (-not $NoPrepare) {
    # Restore all prebuilt sqlite libraries after the build so later flutter test / builds keep working.
    $prepRestore = Join-Path $PSScriptRoot 'prepare_sqlite_assets.ps1'
    & $prepRestore | Out-Null
}

if ($exitCode -eq 0) {
    $listings = @()
    if ($SingleArm64) {
        $listings = @(Get-ChildItem -Path (Join-Path $root 'build\app\outputs\flutter-apk') -Filter 'app-release.apk' -File -ErrorAction SilentlyContinue)
    } else {
        $listings = @(Get-ChildItem -Path (Join-Path $root 'build\app\outputs\flutter-apk') -Filter 'app-*-release.apk' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    }
    if ($listings.Count -gt 0) {
        Write-Host ''
        Write-Host 'Release APKs:'
        foreach ($apk in $listings) {
            $mb = [Math]::Round($apk.Length / 1MB, 2)
            Write-Host ("  {0,-30} {1,8:N2} MB" -f $apk.Name, $mb)
        }
    }
    if (-not $NoObfuscate) {
        Write-Host ''
        Write-Host 'Obfuscation symbols saved in .\symbols\ (app.android-arm64.symbols etc.), not committed (.gitignore).'
        Write-Host 'Decode a stack trace:'
        Write-Host '  flutter symbolize -i crash.txt -d symbols\app.android-arm64.symbols'
        Write-Host '  flutter symbolize -i crash.txt -d symbols\app.android-arm.symbols'
        Write-Host '  flutter symbolize -i crash.txt -d symbols\app.android-x64.symbols'
    }
}

Pop-Location
exit $exitCode
