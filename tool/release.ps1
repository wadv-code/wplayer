# One-click release for wPlayer: bump version -> flutter build multi-ABI release APKs -> collect artifacts into updates\
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tool\release.ps1
#   powershell -ExecutionPolicy Bypass -File tool\release.ps1 -Bump minor
#   powershell -ExecutionPolicy Bypass -File tool\release.ps1 -Version 1.2.0
#   powershell -ExecutionPolicy Bypass -File tool\release.ps1 -Notes "fix: xxx" -Force
#   powershell -ExecutionPolicy Bypass -File tool\release.ps1 -DryRun
#   powershell -ExecutionPolicy Bypass -File tool\release.ps1 -Publish
#
# Behavior:
#   - versionName: patch/minor/major bump (or -Version), buildNumber always +1
#     (versionCode must strictly increase, otherwise OTA clients ignore the package)
#   - runs tool\build_release.ps1 (prepares sqlite assets, builds split APKs for
#     arm64-v8a / armeabi-v7a / x86_64)
#   - copies build\app\outputs\flutter-apk\app-<abi>-release.apk to updates\wplayer-<version>-<abi>.apk
#   - writes updates\version.json for the OTA manifest (url + per-ABI urls map)
#   - syncs lib\ui\widgets\brand_logo.dart kAppVersion with the new version name
#   - on build failure pubspec.yaml and brand_logo.dart are restored
#   - -Publish: requires a clean working tree, commits the version bump, creates
#     tag v<version> and pushes both; the Release workflow builds and uploads assets
#   - -Interactive: asks the user to choose local build or GitHub publish

param(
  [ValidateSet('patch', 'minor', 'major', 'none')]
  [string]$Bump = 'patch',
  [string]$Version,
  [string]$Notes,
  [switch]$Force,
  [string]$ServerBase = 'https://github.com/wadv-code/wplayer/releases/download',
  [switch]$DryRun,
  [switch]$Publish,
  [switch]$Interactive
)

$ErrorActionPreference = 'Stop'

if ($Interactive) {
  Write-Host '=================================================='
  Write-Host '  wPlayer / 知音阁 打包发布'
  Write-Host '=================================================='
  Write-Host '  1. 本地打包（仅构建并生成 updates\ 产物）'
  Write-Host '  2. 发布到 GitHub（构建 + 提交版本 + 推送标签）'
  Write-Host '  0. 退出'
  Write-Host '=================================================='
  while ($true) {
    $choice = (Read-Host '请选择 [1/2/0]').Trim()
    if ($choice -eq '1') { $Publish = $false; break }
    if ($choice -eq '2') { $Publish = $true; break }
    if ($choice -eq '0') { exit 0 }
    Write-Host '输入无效，请输入 1、2 或 0。' -ForegroundColor Yellow
  }
}

$root = Split-Path -Parent $PSScriptRoot
$pubspecPath = Join-Path $root 'pubspec.yaml'
$brandPath = Join-Path $root 'lib\ui\widgets\brand_logo.dart'
$updatesDir = Join-Path $root 'updates'
$manifestPath = Join-Path $updatesDir 'version.json'
$apkDir = Join-Path $root 'build\app\outputs\flutter-apk'
$abis = @('arm64-v8a', 'armeabi-v7a', 'x86_64')
$ServerBase = $ServerBase.TrimEnd('/')

# Same toolchain paths as tool\build_menu.ps1 (only prepended when present).
if (Test-Path 'D:\dev\flutter\bin\flutter.bat') {
  $env:Path = 'D:\dev\flutter\bin;' + $env:Path
}
if (Test-Path 'D:\dev\jdk17\jdk-17.0.21.1+2') {
  $env:JAVA_HOME = 'D:\dev\jdk17\jdk-17.0.21.1+2'
  $env:Path = $env:JAVA_HOME + '\bin;' + $env:Path
}

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$originalPubspec = [System.IO.File]::ReadAllText($pubspecPath)
$originalBrand = [System.IO.File]::ReadAllText($brandPath)

# --- 1. parse current version -------------------------------------------------
$pattern = '(?m)^(version:\s*)(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?\s*$'
$match = [regex]::Match($originalPubspec, $pattern)
if (-not $match.Success) {
  throw 'Cannot find "version: x.y.z+n" line in pubspec.yaml'
}

$major = [int]$match.Groups[2].Value
$minor = [int]$match.Groups[3].Value
$patch = [int]$match.Groups[4].Value
$currentBuild = if ($match.Groups[5].Success) { [int]$match.Groups[5].Value } else { 0 }
$currentName = "$major.$minor.$patch"

# --- 2. compute new version ---------------------------------------------------
if ($Version) {
  if ($Version -notmatch '^\d+\.\d+\.\d+$') {
    throw "-Version must look like 1.2.3 (got '$Version')"
  }
  $newName = $Version
} else {
  switch ($Bump) {
    'major' { $newName = "$($major + 1).0.0" }
    'minor' { $newName = "$major.$($minor + 1).0" }
    'patch' { $newName = "$major.$minor.$($patch + 1)" }
    default { $newName = $currentName }
  }
}
$newBuild = $currentBuild + 1
$newLine = "version: $newName+$newBuild"

Write-Host "Version: $currentName+$currentBuild -> $newName+$newBuild"

if ($DryRun) {
  Write-Host 'DryRun: pubspec.yaml not modified, build skipped.'
  exit 0
}

# --- 2.5 publish preflight ----------------------------------------------------
$tagName = "v$newName"
$branchName = $null
if ($Publish) {
  $status = & git status --porcelain
  if ($LASTEXITCODE -ne 0) {
    throw 'Publish requires a git repository.'
  }
  if ($status) {
    throw 'Working tree is not clean. Commit or stash all changes before publishing to GitHub.'
  }
  $branch = & git symbolic-ref --quiet --short HEAD
  if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($branch)) {
    throw 'Publish requires a checked-out branch (not detached HEAD).'
  }
  $branchName = $branch.Trim()
  & git rev-parse -q --verify "refs/tags/$tagName" 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    throw "Tag $tagName already exists locally. Choose another version."
  }
  & git remote get-url origin 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    throw 'Publish requires a git remote named origin.'
  }
  $remoteTag = & git ls-remote --tags origin "refs/tags/$tagName"
  if ($LASTEXITCODE -ne 0) {
    throw 'Cannot query origin tags. Check network and remote access.'
  }
  if ($remoteTag) {
    throw "Tag $tagName already exists on origin. Choose another version."
  }
  Write-Host "Publish target: origin/$branchName, tag $tagName"
}

# --- 3. update pubspec.yaml and brand_logo.dart kAppVersion -------------------
$updated = [regex]::Replace($originalPubspec, $pattern, $newLine, 1)
[System.IO.File]::WriteAllText($pubspecPath, $updated, $utf8NoBom)

$brandMatch = [regex]::Match($originalBrand, "const String kAppVersion = '[^']*';")
if ($brandMatch.Success) {
  $brandLine = "const String kAppVersion = '$newName';"
  $updatedBrand = $originalBrand.Substring(0, $brandMatch.Index) + $brandLine +
    $originalBrand.Substring($brandMatch.Index + $brandMatch.Length)
  [System.IO.File]::WriteAllText($brandPath, $updatedBrand, $utf8NoBom)
}
Write-Host 'pubspec.yaml updated (and brand_logo.dart kAppVersion synced).'

# --- 4. build multi-ABI release APKs ------------------------------------------
Write-Host 'Building multi-ABI release APKs (tool\build_release.ps1)...'
$buildOk = $false
$buildScript = Join-Path $PSScriptRoot 'build_release.ps1'
Push-Location $root
try {
  & powershell -NoProfile -ExecutionPolicy Bypass -File $buildScript
  $buildOk = ($LASTEXITCODE -eq 0)
} finally {
  Pop-Location
}

if (-not $buildOk) {
  # keep version untouched when the build failed
  [System.IO.File]::WriteAllText($pubspecPath, $originalPubspec, $utf8NoBom)
  [System.IO.File]::WriteAllText($brandPath, $originalBrand, $utf8NoBom)
  Write-Host 'Build failed. pubspec.yaml and brand_logo.dart restored.' -ForegroundColor Red
  exit 1
}

$missing = @()
foreach ($abi in $abis) {
  $src = Join-Path $apkDir "app-$abi-release.apk"
  if (-not (Test-Path $src)) { $missing += $src }
}
if ($missing.Count -gt 0) {
  [System.IO.File]::WriteAllText($pubspecPath, $originalPubspec, $utf8NoBom)
  [System.IO.File]::WriteAllText($brandPath, $originalBrand, $utf8NoBom)
  throw "APK not found: $($missing -join ', ') (pubspec.yaml and brand_logo.dart restored)"
}

# --- 5. collect artifacts into updates\ --------------------------------------
if (-not (Test-Path $updatesDir)) {
  New-Item -ItemType Directory -Path $updatesDir | Out-Null
}

$apkNames = @()
foreach ($abi in $abis) {
  $apkName = "wplayer-$newName-$abi.apk"
  $src = Join-Path $apkDir "app-$abi-release.apk"
  $target = Join-Path $updatesDir $apkName
  Copy-Item -Path $src -Destination $target -Force
  $apkNames += $apkName
}

# reuse last notes when -Notes is not given
if (-not $Notes) {
  if (Test-Path $manifestPath) {
    try {
      $last = [System.IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
      $Notes = $last.notes
    } catch {
      $Notes = $null
    }
  }
  if (-not $Notes) { $Notes = '修复已知问题，优化使用体验。' }
}

$urls = [ordered]@{}
foreach ($abi in $abis) {
  $urls[$abi] = "$ServerBase/v$newName/wplayer-$newName-$abi.apk"
}

$manifest = [ordered]@{
  versionCode = $newBuild
  versionName = $newName
  url         = $urls['arm64-v8a']
  urls        = $urls
  notes       = $Notes
  force       = [bool]$Force
}
$json = $manifest | ConvertTo-Json -Depth 5
[System.IO.File]::WriteAllText($manifestPath, $json, $utf8NoBom)

# --- 6. summary ---------------------------------------------------------------
Write-Host ''
Write-Host 'Release artifacts ready:' -ForegroundColor Green
foreach ($apkName in $apkNames) {
  $size = [math]::Round((Get-Item (Join-Path $updatesDir $apkName)).Length / 1MB, 1)
  Write-Host "  updates\$apkName  ($size MB)"
}
Write-Host '  updates\version.json'
Write-Host ''

if ($Publish) {
  # --- 7. commit version bump, tag and push (triggers GitHub Actions) ---------
  Write-Host "Publishing to GitHub: committing version bump and pushing $tagName..."
  & git add -- pubspec.yaml lib/ui/widgets/brand_logo.dart
  if ($LASTEXITCODE -ne 0) { throw 'git add failed.' }
  & git commit -m "chore(release): $tagName"
  if ($LASTEXITCODE -ne 0) { throw 'git commit failed.' }
  $notesFile = Join-Path $updatesDir 'release-notes.txt'
  [System.IO.File]::WriteAllText($notesFile, $Notes, $utf8NoBom)
  & git tag -a $tagName -F $notesFile
  $tagExit = $LASTEXITCODE
  Remove-Item -Path $notesFile -Force -ErrorAction SilentlyContinue
  if ($tagExit -ne 0) { throw "git tag $tagName failed." }
  & git push origin $branchName
  if ($LASTEXITCODE -ne 0) { throw "git push origin $branchName failed." }
  & git push origin "refs/tags/$tagName"
  if ($LASTEXITCODE -ne 0) { throw "git push tag $tagName failed." }

  Write-Host ''
  Write-Host "Published $tagName to GitHub." -ForegroundColor Green
  Write-Host 'GitHub Actions Release workflow is now building and uploading the APKs.'
  Write-Host "Track it at: https://github.com/wadv-code/wplayer/actions"
} else {
  Write-Host 'Local build complete. No commit, tag or push was performed.' -ForegroundColor Yellow
  Write-Host "To publish, run again and choose publish, or pass -Publish (tag $tagName)."
  Write-Host "Version files changed: $currentName+$currentBuild -> $newName+$newBuild"
}
