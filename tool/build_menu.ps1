# 交互式打包菜单：完整包（分架构）/ 普通包（仅 arm64-v8a 单包）。
# 由根目录 build_apk.cmd 调用。
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# 环境（如路径不同改这里）
$env:JAVA_HOME = 'D:\dev\jdk17\jdk-17.0.21.1+2'
$env:Path = 'D:\dev\flutter\bin;' + $env:JAVA_HOME + '\bin;' + $env:Path

function Show-Menu {
    Clear-Host
    Write-Host '=================================================='
    Write-Host '  wPlayer / 知音阁  APK 打包'
    Write-Host '=================================================='
    Write-Host '  包名: io.github.wadvcode.wplayer    桌面名: 知音阁'
    Write-Host '--------------------------------------------------'
    Write-Host '  1. 完整包 (分架构: arm64-v8a / armeabi-v7a / x86_64)'
    Write-Host '  2. 普通包 (仅 arm64-v8a 单包, 真机常用 app-release.apk)'
    Write-Host '  0. 退出'
    Write-Host '=================================================='
}

function Show-Apks {
    $dir = Join-Path $root 'build\app\outputs\flutter-apk'
    $apks = @(Get-ChildItem -Path $dir -Filter '*release.apk' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($apks.Count -eq 0) {
        Write-Host '  (没有找到 release APK)'
        return
    }
    Write-Host '  产物目录: build\app\outputs\flutter-apk\'
    foreach ($a in $apks) {
        Write-Host ("  {0,-32} {1,7:N2} MB" -f $a.Name, ($a.Length / 1MB))
    }
}

while ($true) {
    Show-Menu
    $choice = Read-Host '请输入编号并回车'
    $choice = "$choice".Trim()
    if ($choice -eq '0') { return }

    $script = Join-Path $PSScriptRoot 'build_release.ps1'
    $rc = 0
    switch ($choice) {
        '1' {
            Write-Host ''
            Write-Host '[完整包] 正在打包所有架构，请稍候...'
            Write-Host ''
            & powershell -NoProfile -ExecutionPolicy Bypass -File $script
            $rc = $LASTEXITCODE
        }
        '2' {
            Write-Host ''
            Write-Host '[普通包] 正在打包 arm64-v8a 单包，请稍候...'
            Write-Host ''
            & powershell -NoProfile -ExecutionPolicy Bypass -File $script -SingleArm64
            $rc = $LASTEXITCODE
        }
        default {
            Write-Host '[无效输入] 请输入 1 / 2 / 0'
            Start-Sleep -Seconds 1
            continue
        }
    }

    Write-Host ''
    if ($rc -eq 0) {
        Write-Host '[成功] 打包完成'
        Show-Apks
    } else {
        Write-Host "[失败] 退出码 $rc，请查看上面的日志"
    }
    Write-Host ''
    Read-Host '按回车返回菜单' | Out-Null
}