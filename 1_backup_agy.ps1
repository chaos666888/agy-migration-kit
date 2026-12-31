[CmdletBinding()]
param(
    [ValidateSet("Prompt", "Full", "ConfigOnly")]
    [string]$Mode = "Prompt",

    [string]$OutputDir = "",

    [switch]$NonInteractive,

    [switch]$SkipProcessCheck
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

function Write-Info([string]$Msg)  { Write-Host "[INFO] $Msg" -ForegroundColor Cyan }
function Write-Ok([string]$Msg)    { Write-Host "[OK]   $Msg" -ForegroundColor Green }
function Write-Warn([string]$Msg)  { Write-Host "[WARN] $Msg" -ForegroundColor Yellow }
function Write-Err([string]$Msg)   { Write-Host "[ERR]  $Msg" -ForegroundColor Red }

function Get-AgyProcesses {
    Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -match '^(Antigravity|agy)$' -or
        ($_.Path -and $_.Path -like '*\Antigravity\*')
    }
}

function Test-FileLocked([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        $fs.Close()
        return $false
    } catch {
        return $true
    }
}

function Get-FolderSizeMB([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return 0 }
    if (-not $item.PSIsContainer) {
        return [math]::Round($item.Length / 1MB, 2)
    }
    $sum = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    if (-not $sum) { return 0 }
    return [math]::Round($sum / 1MB, 2)
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "          Antigravity (AGY) 一键迁移打包工具 (备份端)" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

$tarExe = Join-Path $env:SystemRoot "System32\tar.exe"
if (-not (Test-Path -LiteralPath $tarExe)) {
    $tarCmd = Get-Command tar.exe -ErrorAction SilentlyContinue
    if ($tarCmd) {
        $tarExe = $tarCmd.Source
    } else {
        Write-Err "未找到系统内置 tar.exe，请确认系统为 Windows 10 1803 / Windows 11 及以上版本。"
        exit 1
    }
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $scriptDir "backups"
}
if (-not (Test-Path -LiteralPath $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$userProfile = $env:USERPROFILE
$geminiRoot  = Join-Path $userProfile ".gemini"
$agentsRoot  = Join-Path $userProfile ".agents"

if (-not (Test-Path -LiteralPath $geminiRoot)) {
    Write-Err "未找到 AGY 数据目录：$geminiRoot"
    exit 1
}

# 1. Choose backup mode
if ($Mode -eq "Prompt") {
    if ($NonInteractive) {
        $Mode = "Full"
    } else {
        Write-Host "请选择打包模式：" -ForegroundColor White
        Write-Host "  [1] 完整备份（推荐）：Skills + Plugins + Rules + MCP + 全部聊天记录与 Artifacts" -ForegroundColor Green
        Write-Host "  [2] 仅配置轻量备份  ：Skills + Plugins + Rules + MCP（不含聊天记录与 brain，压缩后约 100 MB）" -ForegroundColor Yellow
        Write-Host ""
        $choice = Read-Host "请输入 1 或 2（直接回车默认选 1）"
        if ([string]::IsNullOrWhiteSpace($choice) -or $choice.Trim() -eq "1") {
            $Mode = "Full"
        } elseif ($choice.Trim() -eq "2") {
            $Mode = "ConfigOnly"
        } else {
            Write-Err "无效选项：$choice"
            exit 1
        }
    }
}

Write-Info "当前模式：$Mode"
Write-Info "当前用户：$env:USERNAME ($userProfile)"

# 2. Check running AGY processes
$summariesDb = Join-Path $geminiRoot "antigravity\conversation_summaries.db"

if ($Mode -eq "Full" -and -not $SkipProcessCheck) {
    while ($true) {
        $procs = @(Get-AgyProcesses)
        $dbLocked = Test-FileLocked $summariesDb

        if ($procs.Count -eq 0 -and -not $dbLocked) {
            Write-Ok "AGY 已完全退出，数据库文件未锁定，可以安全打包。"
            break
        }

        Write-Host ""
        if ($procs.Count -gt 0) {
            Write-Warn "检测到 AGY 仍在运行（共 $($procs.Count) 个进程）！"
        }
        if ($dbLocked) {
            Write-Warn "聊天索引数据库 conversation_summaries.db 当前处于锁定状态！"
        }
        Write-Warn "完整备份前必须彻底退出 AGY（右键系统托盘 -> Quit），否则 SQLite WAL 数据库可能损坏或丢失最近聊天。"
        Write-Host ""

        if ($NonInteractive) {
            Write-Err "非交互模式下检测到 AGY 仍在运行，已中止打包。请先退出 AGY 后重试，或改用 -Mode ConfigOnly。"
            exit 2
        }

        Write-Host "请选择下一步操作：" -ForegroundColor White
        Write-Host "  [R] 我已在托盘手动退出 AGY，重新检测（推荐）"
        Write-Host "  [K] 由脚本自动结束所有 AGY 进程（注意：不要在 AGY 内置终端中选此项）"
        Write-Host "  [2] 改用「仅配置轻量备份」（不打包聊天记录，无需退出 AGY）"
        Write-Host "  [Q] 取消退出"
        $ans = (Read-Host "请输入 R / K / 2 / Q").Trim().ToUpperInvariant()

        if ($ans -eq "R" -or $ans -eq "") {
            Start-Sleep -Seconds 1
            continue
        } elseif ($ans -eq "K") {
            Write-Info "正在关闭 AGY 进程..."
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
            continue
        } elseif ($ans -eq "2") {
            $Mode = "ConfigOnly"
            Write-Info "已切换为仅配置轻量备份（ConfigOnly）。"
            break
        } else {
            Write-Warn "已取消打包。"
            exit 0
        }
    }
} elseif ($Mode -eq "ConfigOnly") {
    $procs = @(Get-AgyProcesses)
    if ($procs.Count -gt 0) {
        Write-Info "检测到 AGY 正在运行，但轻量配置备份不涉及聊天数据库，可继续打包。"
    }
}

# 3. Build relative path list (relative to $userProfile)
$candidateRelPaths = New-Object System.Collections.Generic.List[string]
$candidateRelPaths.Add(".gemini/config")
$candidateRelPaths.Add(".agents")
$candidateRelPaths.Add(".gemini/GEMINI.md")

if ($Mode -eq "Full") {
    $fullExtras = @(
        ".gemini/antigravity/conversations",
        ".gemini/antigravity/brain",
        ".gemini/antigravity/conversation_summaries.db",
        ".gemini/antigravity/conversation_summaries.db-wal",
        ".gemini/antigravity/conversation_summaries.db-shm",
        ".gemini/antigravity/annotations",
        ".gemini/antigravity/chapter_titles",
        ".gemini/antigravity/knowledge",
        ".gemini/antigravity/browserAllowlist.txt",
        ".gemini/antigravity/user_settings.pb",
        ".gemini/antigravity/antigravity_state.pbtxt",
        ".gemini/antigravity/code_tracker",
        ".gemini/antigravity/implicit"
    )
    foreach ($p in $fullExtras) {
        $candidateRelPaths.Add($p)
    }
}

$includedItems = New-Object System.Collections.Generic.List[object]
$tarRelPaths   = New-Object System.Collections.Generic.List[string]
$totalEstMB    = 0.0

Write-Host ""
Write-Info "正在扫描待打包目录..."
foreach ($rel in $candidateRelPaths) {
    $winRel = $rel -replace '/', '\'
    $fullPath = Join-Path $userProfile $winRel
    if (Test-Path -LiteralPath $fullPath) {
        $sizeMB = Get-FolderSizeMB $fullPath
        $totalEstMB += $sizeMB
        $tarRelPaths.Add($rel)
        $includedItems.Add([PSCustomObject]@{
            path   = $rel
            sizeMB = $sizeMB
        })
        Write-Host ("   + {0,-52} ({1,8} MB)" -f $rel, $sizeMB) -ForegroundColor Gray
    }
}

if ($tarRelPaths.Count -eq 0) {
    Write-Err "没有找到任何可备份的 AGY 文件。"
    exit 1
}

Write-Host ""
Write-Info ("快速扫描大小：{0:N2} MB（供参考，实际打包会完整包含超长路径文件）" -f $totalEstMB)

# 4. Generate manifest in temp directory
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$modeTag   = if ($Mode -eq "Full") { "full" } else { "config-only" }
$archiveName = "agy-backup-$modeTag-$timestamp.tar.gz"
$archivePath = Join-Path $OutputDir $archiveName

$tmpMetaDir = Join-Path $env:TEMP ("agy_meta_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmpMetaDir -Force | Out-Null

try {
    $pythonCmd = Get-Command python -ErrorAction SilentlyContinue
    $nodeCmd   = Get-Command node -ErrorAction SilentlyContinue
    $uvxCmd    = Get-Command uvx -ErrorAction SilentlyContinue

    $manifest = [ordered]@{
        schemaVersion     = 1
        createdAt         = (Get-Date).ToString("o")
        mode              = $Mode
        sourceHost        = $env:COMPUTERNAME
        sourceUser        = $env:USERNAME
        sourceUserProfile = $userProfile
        osPlatform        = "Windows"
        detectedRuntimes  = [ordered]@{
            python = if ($pythonCmd) { $pythonCmd.Source } else { $null }
            node   = if ($nodeCmd)   { $nodeCmd.Source }   else { $null }
            uvx    = if ($uvxCmd)    { $uvxCmd.Source }    else { $null }
        }
        estimatedRawMB    = [math]::Round($totalEstMB, 2)
        includedItems     = $includedItems
    }

    $manifestPath = Join-Path $tmpMetaDir "migration_manifest.json"
    $manifestJson = $manifest | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($manifestPath, $manifestJson, (New-Object System.Text.UTF8Encoding($false)))

    # 5. Run tar.exe
    Write-Info "开始压缩打包（完整备份约需 1-3 分钟，请勿关闭窗口）..."
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    $tarArgs = New-Object System.Collections.Generic.List[string]
    $tarArgs.Add("-czf")
    $tarArgs.Add($archivePath)
    $tarArgs.Add("--exclude=__pycache__")
    $tarArgs.Add("--exclude=*.pyc")
    $tarArgs.Add("-C")
    $tarArgs.Add($tmpMetaDir)
    $tarArgs.Add("migration_manifest.json")
    $tarArgs.Add("-C")
    $tarArgs.Add($userProfile)
    foreach ($rel in $tarRelPaths) {
        $tarArgs.Add($rel)
    }

    & $tarExe @tarArgs
    $tarExit = $LASTEXITCODE
    $sw.Stop()

    if ($tarExit -ne 0 -or -not (Test-Path -LiteralPath $archivePath)) {
        Write-Err "tar.exe 打包失败（退出码：$tarExit）。"
        exit 1
    }

    $finalSizeMB = [math]::Round(((Get-Item -LiteralPath $archivePath).Length / 1MB), 2)
    Write-Host ""
    Write-Ok "打包完成！耗时：$([math]::Round($sw.Elapsed.TotalSeconds, 1)) 秒"
    Write-Ok "备份文件：$archivePath"
    Write-Ok "压缩体积：$finalSizeMB MB"
    Write-Host ""
    Write-Host "---------------- 下一步换机操作 ----------------" -ForegroundColor Cyan
    Write-Host "1. 把整个文件夹复制到 U 盘或网盘带到新电脑：" -ForegroundColor White
    Write-Host "   $scriptDir" -ForegroundColor Yellow
    Write-Host "2. 在新电脑安装并登录一次 AGY，然后彻底退出 AGY。" -ForegroundColor White
    Write-Host "3. 在新电脑双击运行：2_新电脑一键恢复.bat" -ForegroundColor Green
    Write-Host "------------------------------------------------" -ForegroundColor Cyan
}
finally {
    if (Test-Path -LiteralPath $tmpMetaDir) {
        Remove-Item -LiteralPath $tmpMetaDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
