<#
  工程备份 / backup.ps1
  --------------------------------------------------------------------------
  每次修改源码前，先把当前源码打包成 zip 放进 工程备份\，并在
  村民繁殖观测工程备份.txt 里追加一条记录（时间 / 版本 / 即将进行的操作）。

  用法（在工程根目录执行）：
      pwsh -NoProfile -File tools\backup.ps1 -Action "把 gradle.properties 改成 26.4 坐标"

  -Action 写的就是「即将进行的操作是什么」。
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Action,
    [string]$Tag = ''
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$backupDir = Join-Path $root '工程备份'
$ledger = Join-Path $root '村民繁殖观测工程备份.txt'

if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir | Out-Null }

# 版本号从 gradle.properties 读，避免硬编码
$propsPath = Join-Path $root 'gradle.properties'
$version = 'unknown'
if (Test-Path $propsPath) {
    $line = Select-String -Path $propsPath -Pattern '^\s*version=' | Select-Object -First 1
    if ($line) { $version = ($line.Line -split '=', 2)[1].Trim() }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$safeTag = if ($Tag) { "-$Tag" } else { '' }
$zipName = "villager-breeding-watch-源码备份-v$version$safeTag-$stamp.zip"
$zipPath = Join-Path $backupDir $zipName

# 只备份源码与配置，不含 .git / build / 大缓存（按目录名在任意层级排除）
$excludeDirs = @('.git', 'build', '.gradle', '.gradle-home', '工程备份', 'run', '.idea', 'out', '.cache')

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("vbw-src-" + $stamp)
try {
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null

    # robocopy 的 /XD 支持按目录名在任意深度排除，比自己递归拷贝可靠
    $xd = $excludeDirs | ForEach-Object { "/XD"; $_ }
    $null = robocopy $root $tmp /E /NFL /NDL /NJH /NJS /NP @xd
    if ($LASTEXITCODE -ge 8) { throw "robocopy 失败，exit=$LASTEXITCODE" }

    Compress-Archive -Path (Join-Path $tmp '*') -DestinationPath $zipPath -CompressionLevel Optimal
}
finally {
    if (Test-Path $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

$sizeKb = [math]::Round((Get-Item -LiteralPath $zipPath).Length / 1KB, 1)
$stampHuman = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

$record = @"
========================================================
时间      : $stampHuman
源码版本  : v$version
备份文件  : 工程备份\$zipName  ($sizeKb KB)
即将进行  : $Action
--------------------------------------------------------

"@

if (-not (Test-Path $ledger)) {
    $header = @"
# 村民繁殖观测（Villager Breeding Watch）工程备份记录
#
# 约定：每次改动源码之前，先用 tools\backup.ps1 打一次源码 zip 备份并在此登记。
# 作者：黑山大叔  主页：https://space.bilibili.com/19428259
#                  GitHub：https://github.com/heiheids
# ========================================================

"@
    Set-Content -LiteralPath $ledger -Value $header -Encoding utf8NoBOM
}

Add-Content -LiteralPath $ledger -Value $record -Encoding utf8NoBOM

Write-Output "备份完成: 工程备份\$zipName ($sizeKb KB)"
Write-Output "登记完成: 村民繁殖观测工程备份.txt"
