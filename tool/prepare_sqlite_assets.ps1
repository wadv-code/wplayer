# Copy prebuilt sqlite3 libraries from third_party/ to the project root.
# sqlite3 3.9.3 build hook reads them from the root (`source: test-sqlite3; directory: .`).
# Run this before `flutter test` / `flutter build apk` in offline environments.
#
# Optional parameters (no parameters = old behaviour, copy everything):
#   -Abis <list>    only copy libsqlite3.<abi>.android.so for the given Android ABIs,
#                   e.g. -Abis arm64-v8a or -Abis "arm64-v8a,armeabi-v7a,x86_64".
#                   Short names arm64 / arm / x86_64 are accepted too.
#                   x86 (32-bit emulator) has no prebuilt library in third_party;
#                   it is skipped with a note (a single-ABI build only reads its own file).
#   -NoWindowsDll   do not copy sqlite3.x64.windows.dll (Windows test dll).
#   -Clean          remove libsqlite3.*.android.so from the root before copying.
# Examples:
#   powershell -ExecutionPolicy Bypass -File tool/prepare_sqlite_assets.ps1
#   powershell -ExecutionPolicy Bypass -File tool/prepare_sqlite_assets.ps1 -Abis arm64-v8a -NoWindowsDll -Clean
param(
    [string[]]$Abis,
    [switch]$NoWindowsDll,
    [switch]$Clean
)

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $scriptDir) { $scriptDir = $PSScriptRoot }
$root = if (Test-Path (Join-Path $scriptDir 'third_party')) { $scriptDir } else { Split-Path -Parent $scriptDir }
$src = Join-Path $root 'third_party'
if (-not (Test-Path $src)) {
    Write-Error "third_party directory not found: $src"
    exit 1
}

# Accept -Abis a,b or -Abis a -Abis b, and comma/semicolon/space separated items.
$requested = @()
foreach ($item in $Abis) {
    if ($null -eq $item) { continue }
    foreach ($part in ($item -split '[,;\s]+')) {
        if ($part) {
            $trimmed = $part.Trim()
            if ($trimmed.Length -gt 0) { $requested += $trimmed.ToLowerInvariant() }
        }
    }
}
$unique = @{}
$keep = @()
foreach ($r in $requested) {
    if (-not $unique.ContainsKey($r)) {
        $unique[$r] = $true
        $keep += $r
    }
}
$requested = $keep

$abiMap = @{
    'arm64-v8a'   = 'libsqlite3.arm64.android.so'
    'arm64'       = 'libsqlite3.arm64.android.so'
    'armeabi-v7a' = 'libsqlite3.arm.android.so'
    'armeabi'     = 'libsqlite3.arm.android.so'
    'arm'         = 'libsqlite3.arm.android.so'
    'x86_64'      = 'libsqlite3.x64.android.so'
    'x64'         = 'libsqlite3.x64.android.so'
}
# ABIs without a prebuilt library in third_party/. Not an error: a single-ABI build
# only reads its own file (libsqlite3.arm64.android.so etc.), so an ABI without a
# library just cannot be packaged until the file is added to third_party/.
$knownNoLib = @('x86')

$selList = @()
if ($requested.Count -gt 0) {
    foreach ($abi in $requested) {
        if ($knownNoLib -contains $abi) {
            Write-Host "NOTE: no prebuilt libsqlite3 library for '$abi' in third_party; skipped (arm64-v8a / armeabi-v7a builds do not need it)."
            continue
        }
        if (-not $abiMap.ContainsKey($abi)) {
            Write-Host "WARNING: unknown ABI '$abi'; expected one of arm64-v8a, armeabi-v7a, x86_64."
            continue
        }
        if ($selList -notcontains $abiMap[$abi]) { $selList += $abiMap[$abi] }
    }
    if ($selList.Count -eq 0) {
        Write-Host "ERROR: no usable ABI in -Abis '$($Abis -join ' ')'; known ABIs: arm64-v8a, armeabi-v7a, x86_64."
        exit 1
    }
}

if ($Clean) {
    Get-ChildItem -Path $root -Filter 'libsqlite3.*.android.so' -File -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item $_.FullName -Force
        Write-Host "Removed stale $($_.Name)"
    }
}

$copied = @()
$missing = @()
Get-ChildItem -Path $src -File | ForEach-Object {
    $name = $_.Name
    $want = $true
    if ($name -like 'libsqlite3.*.android.so') {
        if ($selList.Count -gt 0 -and ($selList -notcontains $name)) { $want = $false }
    } elseif (($name -eq 'sqlite3.x64.windows.dll') -and $NoWindowsDll) {
        $want = $false
    }
    if ($want) {
        Copy-Item $_.FullName (Join-Path $root $name) -Force
        $copied += $name
    }
}

if ($selList.Count -gt 0) {
    foreach ($so in $selList) {
        if ($copied -notcontains $so) { $missing += $so }
    }
    if ($missing.Count -gt 0) {
        Write-Host "ERROR: missing prebuilt sqlite3 libraries in ${src}: $($missing -join ', ')"
        exit 1
    }
}

Write-Host "Copied SQLite prebuilt libraries from $src to $root : $($copied -join ', ')"
