<#
  打包 / package.ps1
  --------------------------------------------------------------------------
  把「程序 + 源码 + 中英文使用说明 + 技术说明」打成一个 zip，放进 工程备份\。

  用法（在工程根目录执行，先确保两边都 build 过）：
      pwsh -NoProfile -File tools\package.ps1

  规则（见 AGENTS.md）：
    · 产物名 = 模组名-加载器-游戏版本-版本号.zip
    · 版本号从 gradle.properties 读，两处（根/neoforge）必须一致
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$backupDir = Join-Path $root '工程备份'
if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir | Out-Null }

function Get-Prop([string]$file, [string]$key) {
    $line = Select-String -Path $file -Pattern "^\s*$key\s*=" | Select-Object -First 1
    if (-not $line) { return '' }
    return ($line.Line -split '=', 2)[1].Trim()
}

$version = Get-Prop (Join-Path $root 'gradle.properties') 'version'
$neoVersion = Get-Prop (Join-Path $root 'neoforge\gradle.properties') 'version'
$mc = Get-Prop (Join-Path $root 'gradle.properties') 'minecraft_version'
if ($version -ne $neoVersion) {
    throw "两个分支版本号不一致：Fabric=$version NeoForge=$neoVersion（先统一再打包）"
}

$fabricJar = Join-Path $root "build\libs\villager-breeding-watch-fabric-$mc-$version.jar"
$neoJar = Join-Path $root "neoforge\build\libs\villager-breeding-watch-neoforge-$mc-$version.jar"
if (-not (Test-Path $fabricJar)) { throw "缺少 Fabric 产物：$fabricJar（先跑 tools\build.ps1）" }
if (-not (Test-Path $neoJar)) { throw "缺少 NeoForge 产物：$neoJar（先跑 neoforge\gradlew.bat build）" }

$stageName = "villager-breeding-watch-fabric-neoforge-$mc-$version"
$stage = Join-Path $root "build\pkg\$stageName"
if (Test-Path $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage -Force | Out-Null

# --- 1. 模组本体 ---
$mods = Join-Path $stage 'mods'
New-Item -ItemType Directory -Path $mods | Out-Null
Copy-Item $fabricJar, $neoJar -Destination $mods

# --- 2. 源码（只要工程目录内的源与脚本） ---
$src = Join-Path $stage '源码-source'
New-Item -ItemType Directory -Path $src | Out-Null
$xd = @('/XD', '.git', 'build', '.gradle', '.gradle-home', '工程备份', 'run', '.idea', 'out', '.cache')
foreach ($p in 'src', 'neoforge\src', 'tools', 'docs') {
    $from = Join-Path $root $p
    if (-not (Test-Path $from)) { continue }
    $to = Join-Path $src $p
    $null = robocopy $from $to /E /NFL /NDL /NJH /NJS /NP @xd
    if ($LASTEXITCODE -ge 8) { throw "复制源码失败：$p (exit=$LASTEXITCODE)" }
}
foreach ($f in 'build.gradle', 'settings.gradle', 'gradle.properties', 'README.md', 'LICENSE',
        'AGENTS.md', 'gradlew', 'gradlew.bat', 'neoforge\build.gradle', 'neoforge\settings.gradle',
        'neoforge\gradle.properties', 'neoforge\gradlew', 'neoforge\gradlew.bat') {
    $from = Join-Path $root $f
    if (Test-Path $from) {
        $to = Join-Path $src $f
        New-Item -ItemType Directory -Path (Split-Path -Parent $to) -Force | Out-Null
        Copy-Item $from $to -Force
    }
}
# gradle wrapper 的 jar 与配置要带上，否则源码包不能直接构建
foreach ($gw in 'gradle', 'neoforge\gradle') {
    $from = Join-Path $root $gw
    if (Test-Path $from) {
        $null = robocopy $from (Join-Path $src $gw) /E /NFL /NDL /NJH /NJS /NP @xd
    }
}

# --- 3. 说明文档（把 ${VERSION} 替换成真实版本） ---
foreach ($doc in '使用说明-中英.txt', '技术说明.txt') {
    $from = Join-Path $root (Join-Path 'docs\package' $doc)
    if (-not (Test-Path $from)) { throw "缺少说明文档：$from" }
    $text = (Get-Content $from -Raw -Encoding utf8).Replace('${VERSION}', $version)
    [System.IO.File]::WriteAllText((Join-Path $stage $doc), $text, (New-Object System.Text.UTF8Encoding($false)))
}

# --- 4. 打包 ---
$zip = Join-Path $backupDir "$stageName.zip"
if (Test-Path $zip) { Remove-Item -LiteralPath $zip -Force }
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal

$sizeMb = [math]::Round((Get-Item -LiteralPath $zip).Length / 1MB, 2)
Write-Output "打包完成: 工程备份\$stageName.zip ($sizeMb MB)"

# 登记到备份簿
$ledger = Join-Path $root '村民繁殖观测工程备份.txt'
$record = @"
========================================================
时间      : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
类型      : 交付打包
包文件    : 工程备份\$stageName.zip ($sizeMb MB)
内容      : mods\ 两个 jar + 源码 + 使用说明-中英.txt + 技术说明.txt
版本      : v$version (MC $mc)
--------------------------------------------------------

"@
Add-Content -LiteralPath $ledger -Value $record -Encoding utf8NoBOM
