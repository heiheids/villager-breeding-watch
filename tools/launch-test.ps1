<#
  真机启动测试 / launch-test.ps1
  --------------------------------------------------------------------------
  按版本 JSON 直接拼出 java 命令行，启动指定实例（离线账号），用于验证模组
  "真的能进游戏"，而不是只看编译通过。

  用法（在工程根目录执行）：
      pwsh -NoProfile -File tools\launch-test.ps1 -Instance "26.4-Fabric" -WaitSeconds 150

  参数：
      -Instance     版本文件夹名（在 .minecraft\versions\ 下）
      -Root         启动器根目录，默认从环境变量 VBW_MC_ROOT 读，缺省向上两级推不出来就报错
      -WaitSeconds  等待多少秒后自动关掉游戏（看日志用）
      -Username     离线用户名，默认 VBWTest
      -NoKill       不自动关，留给你自己进世界（会一直占着窗口）

  产物：build\launch-<Instance>.log（java 进程的 stdout/stderr）
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Instance,
    [string]$Root = $env:VBW_MC_ROOT,
    [int]$WaitSeconds = 150,
    [string]$Username = 'VBWTest',
    [string]$QuickPlay = '',
    [switch]$NoKill
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$proj = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $proj 'build'
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir | Out-Null }

if (-not $Root) {
    throw '请用 -Root 指定 .minecraft 所在目录，或设置环境变量 VBW_MC_ROOT。'
}
if (-not (Test-Path $Root)) { throw "根目录不存在: $Root" }

$verDir = Join-Path $Root "versions\$Instance"
$jsonPath = Join-Path $verDir "$Instance.json"
if (-not (Test-Path $jsonPath)) { throw "找不到版本 JSON: $jsonPath" }
$v = Get-Content $jsonPath -Raw -Encoding utf8 | ConvertFrom-Json

$libDir = Join-Path $Root 'libraries'
$natives = Join-Path $verDir 'natives-windows-x86_64'

# --- classpath：优先用 downloads.artifact.path，再退回 name 推导 ---
$cp = @()
foreach ($lib in $v.libraries) {
    if ($lib.downloads -and $lib.downloads.artifact -and $lib.downloads.artifact.path) {
        $p = Join-Path $libDir ($lib.downloads.artifact.path -replace '/', '\')
    } else {
        $parts = $lib.name -split ':'
        if ($parts.Count -lt 3) { continue }
        $p = Join-Path $libDir (($parts[0] -replace '\.', '\') + "\$($parts[1])\$($parts[2])\$($parts[1])-$($parts[2]).jar")
    }
    if (Test-Path $p) { $cp += $p }
}
$cp += (Join-Path $verDir "$Instance.jar")

$gameDir = $verDir
$assetsDir = Join-Path $Root 'assets'

# --- 参数替换表 ---
$map = @{
    '${auth_player_name}'  = $Username
    '${version_name}'      = $Instance
    '${game_directory}'    = $gameDir
    '${assets_root}'       = $assetsDir
    '${assets_index_name}' = "$($v.assetIndex.id)"
    '${auth_uuid}'         = [guid]::NewGuid().ToString('N')
    '${auth_access_token}' = '0'
    '${clientid}'          = '0'
    '${auth_xuid}'         = '0'
    '${version_type}'      = 'release'
    '${user_type}'         = 'legacy'
    '${natives_directory}' = $natives
    '${launcher_name}'     = 'vbw-test'
    '${launcher_version}'  = '1'
    '${classpath}'         = ($cp -join ';')
    # NeoForge 的启动器把这几项交给外面填，不填它就会报
    # "Libraries directory is not readable: ${library_directory}" / "installation is corrupted"
    '${library_directory}' = $libDir
    '${classpath_separator}' = ';'
    '${primary_jar}'       = (Join-Path $verDir "$Instance.jar")
}

function Expand-Args([object[]]$arr) {
    $outArgs = @()
    foreach ($a in $arr) {
        if ($a -is [string]) { $outArgs += $a; continue }
        # 形如 { rules, value } 的条目：只处理不带 rules 的
        if ($a.value -and -not $a.rules) { $outArgs += $a.value }
    }
    $outArgs | ForEach-Object {
        $s = $_
        foreach ($k in $map.Keys) { $s = $s.Replace($k, $map[$k]) }
        $s
    }
}

$jvmArgs = @('-Xmx2G', "-Djava.library.path=$natives", "-Dorg.lwjgl.librarypath=$natives")
$jvmArgs += Expand-Args $v.arguments.jvm
$gameArgs = Expand-Args $v.arguments.game

# 直接进世界：用于验证 HUD / 射线 / 扫描链路是否真的跑起来（只读日志即可判断）
if ($QuickPlay) {
    $gameArgs += @('--quickPlaySingleplayer', $QuickPlay)
}

$java = Join-Path $env:JAVA_HOME 'bin\java.exe'
if (-not (Test-Path $java)) { throw "JAVA_HOME 里没有 java.exe: $java" }

$logFile = Join-Path $outDir "launch-$Instance.log"
Write-Host "启动 $Instance ..."
Write-Host "  日志: $logFile"

$argList = @()
$argList += $jvmArgs
$argList += $v.mainClass
$argList += $gameArgs

$p = Start-Process -FilePath $java -ArgumentList $argList -WorkingDirectory $gameDir `
    -RedirectStandardOutput $logFile -RedirectStandardError "$logFile.err" -PassThru -WindowStyle Minimized

Write-Host ("  pid={0}" -f $p.Id)

if ($NoKill) {
    Write-Host "  手动模式：进程留给桌面，自行进世界后关闭。"
    return
}

$deadline = (Get-Date).AddSeconds($WaitSeconds)
while ((Get-Date) -lt $deadline -and -not $p.HasExited) { Start-Sleep -Seconds 3 }

if (-not $p.HasExited) {
    Write-Host "  到时，结束进程 $($p.Id)"
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
} else {
    Write-Host ("  进程自行退出，exit={0}" -f $p.ExitCode)
}

# 关键行摘要
$latest = Join-Path $gameDir 'logs\latest.log'
if (Test-Path $latest) {
    Write-Host '--- latest.log 里的模组相关行 ---'
    Select-String -Path $latest -Pattern '\[VBW\]|villagerbreedingwatch|Villager Breeding Watch|ERROR|Exception' |
        Select-Object -First 30 | ForEach-Object { Write-Host $_.Line }
}
