[CmdletBinding()]
param(
    [string]$ArchivePath = "",

    [string]$TargetProfile = "",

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

function Replace-LiteralCaseInsensitive([string]$Text, [string]$OldValue, [string]$NewValue) {
    if ([string]::IsNullOrEmpty($OldValue) -or $OldValue -ieq $NewValue) {
        return $Text
    }
    $pattern = [regex]::Escape($OldValue)
    $safeReplacement = $NewValue.Replace('$', '$$')
    return [regex]::Replace($Text, $pattern, $safeReplacement, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
}

function Convert-ProfileToFileUriPath([string]$ProfilePath) {
    # Example: C:\Users\alice -> c%3A/Users/alice
    $norm = $ProfilePath.TrimEnd('\', '/')
    if ($norm -match '^([A-Za-z]):[\\/](.*)$') {
        $drive = $Matches[1].ToLowerInvariant()
        $rest  = ($Matches[2] -replace '\\', '/')
        return "${drive}%3A/${rest}"
    }
    return ($norm -replace '\\', '/')
}

function Resolve-NewExecutable([string]$OldCmd, [string]$TargetHome) {
    if ([string]::IsNullOrWhiteSpace($OldCmd)) { return $null }
    if (Test-Path -LiteralPath $OldCmd) { return $OldCmd }

    $leaf = Split-Path -Leaf $OldCmd
    $base = [System.IO.Path]::GetFileNameWithoutExtension($leaf).ToLowerInvariant()

    # Try PATH first
    $cmd = Get-Command $leaf -ErrorAction SilentlyContinue
    if (-not $cmd) { $cmd = Get-Command $base -ErrorAction SilentlyContinue }
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
        return $cmd.Source
    }

    # Try common Windows locations
    $candidates = @()
    if ($base -match '^python') {
        $candidates += @(
            "C:\Python313\python.exe",
            "C:\Python312\python.exe",
            "C:\Python311\python.exe",
            (Join-Path $TargetHome "AppData\Local\Programs\Python\Python313\python.exe"),
            (Join-Path $TargetHome "AppData\Local\Programs\Python\Python312\python.exe"),
            (Join-Path $TargetHome "AppData\Local\Programs\Python\Python311\python.exe")
        )
    } elseif ($base -eq "node") {
        $candidates += @(
            "C:\Program Files\nodejs\node.exe",
            (Join-Path $TargetHome "AppData\Roaming\nvm\current\node.exe")
        )
    } elseif ($base -eq "uvx") {
        $candidates += @(
            (Join-Path $TargetHome ".local\bin\uvx.exe"),
            (Join-Path $TargetHome ".cargo\bin\uvx.exe"),
            (Join-Path $TargetHome "AppData\Roaming\Python\Python313\Scripts\uvx.exe"),
            (Join-Path $TargetHome "AppData\Roaming\Python\Python312\Scripts\uvx.exe")
        )
    }

    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return $null
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "          Antigravity (AGY) 新电脑一键恢复工具 (恢复端)" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

$tarExe = Join-Path $env:SystemRoot "System32\tar.exe"
if (-not (Test-Path -LiteralPath $tarExe)) {
    $tarCmd = Get-Command tar.exe -ErrorAction SilentlyContinue
    if ($tarCmd) { $tarExe = $tarCmd.Source }
    else {
        Write-Err "未找到系统内置 tar.exe。"
        exit 1
    }
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($TargetProfile)) {
    $TargetProfile = $env:USERPROFILE
}
$isLiveRestore = ($TargetProfile.TrimEnd('\') -ieq $env:USERPROFILE.TrimEnd('\'))

# 1. Locate archive
if ([string]::IsNullOrWhiteSpace($ArchivePath)) {
    $backupDir = Join-Path $scriptDir "backups"
    $archives = @()
    if (Test-Path -LiteralPath $backupDir) {
        $archives = @(Get-ChildItem -LiteralPath $backupDir -Filter "agy-backup-*.tar.gz" -File | Sort-Object LastWriteTime -Descending)
    }
    if ($archives.Count -eq 0) {
        $archives = @(Get-ChildItem -LiteralPath $scriptDir -Filter "*.tar.gz" -File | Sort-Object LastWriteTime -Descending)
    }

    if ($archives.Count -eq 0) {
        Write-Err "未在 $backupDir 中找到 agy-backup-*.tar.gz 备份包。"
        Write-Host "请先在旧电脑运行 1_一键打包备份.bat，并将整个 agy-migration-kit 文件夹复制到新电脑。" -ForegroundColor Yellow
        exit 1
    } elseif ($archives.Count -eq 1 -or $NonInteractive) {
        $ArchivePath = $archives[0].FullName
    } else {
        Write-Host "检测到多个备份包，请选择要恢复的一个：" -ForegroundColor White
        for ($i = 0; $i -lt $archives.Count; $i++) {
            $a = $archives[$i]
            $mb = [math]::Round($a.Length / 1MB, 2)
            Write-Host ("  [{0}] {1}  ({2} MB, {3})" -f ($i + 1), $a.Name, $mb, $a.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
        }
        $sel = Read-Host "请输入序号（直接回车默认选 1）"
        if ([string]::IsNullOrWhiteSpace($sel)) {
            $ArchivePath = $archives[0].FullName
        } else {
            $idx = 0
            if (-not [int]::TryParse($sel, [ref]$idx) -or $idx -lt 1 -or $idx -gt $archives.Count) {
                Write-Err "无效序号：$sel"
                exit 1
            }
            $ArchivePath = $archives[$idx - 1].FullName
        }
    }
}

if (-not (Test-Path -LiteralPath $ArchivePath)) {
    Write-Err "指定的备份文件不存在：$ArchivePath"
    exit 1
}

Write-Info "准备恢复备份包：$ArchivePath"

# 2. Read manifest from archive
$tmpMetaDir = Join-Path $env:TEMP ("agy_restore_meta_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmpMetaDir -Force | Out-Null
$manifest = $null

try {
    & $tarExe -xzf $ArchivePath --fast-read -C $tmpMetaDir "migration_manifest.json" 2>$null
    if ($LASTEXITCODE -ne 0) {
        & $tarExe -xzf $ArchivePath -C $tmpMetaDir "migration_manifest.json" 2>$null
    }
    $manifestPath = Join-Path $tmpMetaDir "migration_manifest.json"
    if (Test-Path -LiteralPath $manifestPath) {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
} finally {
    if (Test-Path -LiteralPath $tmpMetaDir) {
        Remove-Item -LiteralPath $tmpMetaDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$sourceUser        = if ($manifest -and $manifest.sourceUser)        { [string]$manifest.sourceUser }        else { "" }
$sourceUserProfile = if ($manifest -and $manifest.sourceUserProfile) { [string]$manifest.sourceUserProfile } else { "" }
$backupMode        = if ($manifest -and $manifest.mode)              { [string]$manifest.mode }              else { "Unknown" }
$createdAt         = if ($manifest -and $manifest.createdAt)         { [string]$manifest.createdAt }         else { "Unknown" }

Write-Host ""
Write-Host "---------------- 备份包信息 ----------------" -ForegroundColor Cyan
Write-Host "  备份模式  ：$backupMode"
Write-Host "  备份时间  ：$createdAt"
Write-Host "  旧电脑用户：$sourceUser ($sourceUserProfile)"
Write-Host "  新目标目录：$TargetProfile"
Write-Host "--------------------------------------------" -ForegroundColor Cyan
Write-Host ""

# 3. Check AGY processes (only for live profile restore)
if ($isLiveRestore -and -not $SkipProcessCheck) {
    while ($true) {
        $procs = @(Get-AgyProcesses)
        if ($procs.Count -eq 0) {
            Write-Ok "未检测到正在运行的 AGY 进程，可以安全恢复。"
            break
        }
        Write-Warn "检测到 AGY 仍在运行（共 $($procs.Count) 个进程）！恢复前请务必彻底退出 AGY。"
        if ($NonInteractive) {
            Write-Err "非交互模式下检测到 AGY 正在运行，已中止恢复。"
            exit 2
        }
        Write-Host "  [R] 我已手动退出 AGY，重新检测"
        Write-Host "  [K] 由脚本自动结束 AGY 进程"
        Write-Host "  [Q] 取消恢复"
        $ans = (Read-Host "请输入 R / K / Q").Trim().ToUpperInvariant()
        if ($ans -eq "R" -or $ans -eq "") {
            Start-Sleep -Seconds 1
            continue
        } elseif ($ans -eq "K") {
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
            continue
        } else {
            Write-Warn "已取消恢复。"
            exit 0
        }
    }
}

# 4. Confirm before overwrite
if (-not $NonInteractive) {
    Write-Warn "即将把备份包解压并覆盖到：$TargetProfile\.gemini 与 $TargetProfile\.agents"
    Write-Info "（如果目标已有 .gemini\config，脚本会自动先做一份安全备份）"
    $confirm = (Read-Host "确认开始恢复？请输入 Y 继续，其他键取消").Trim().ToUpperInvariant()
    if ($confirm -ne "Y") {
        Write-Warn "已取消恢复。"
        exit 0
    }
}

if (-not (Test-Path -LiteralPath $TargetProfile)) {
    New-Item -ItemType Directory -Path $TargetProfile -Force | Out-Null
}

# 5. Safety snapshot of existing target config
$targetGeminiDir = Join-Path $TargetProfile ".gemini"
$targetConfigDir = Join-Path $targetGeminiDir "config"
if (Test-Path -LiteralPath $targetConfigDir) {
    $snapDir = Join-Path $targetGeminiDir ("pre-restore-backup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
    Write-Info "正在备份目标机器原有 config 到：$snapDir"
    New-Item -ItemType Directory -Path $snapDir -Force | Out-Null
    Copy-Item -LiteralPath $targetConfigDir -Destination (Join-Path $snapDir "config") -Recurse -Force
    Write-Ok "原有配置已安全快照。"
}

# 6. Extract archive to target profile
Write-Info "正在解压备份包到 $TargetProfile（完整备份约需 1-2 分钟）..."
$sw = [System.Diagnostics.Stopwatch]::StartNew()
& $tarExe -xzf $ArchivePath --exclude="migration_manifest.json" -C $TargetProfile
$tarExit = $LASTEXITCODE
$sw.Stop()

if ($tarExit -ne 0) {
    Write-Err "解压失败（tar 退出码：$tarExit）。"
    exit 1
}
Write-Ok "文件解压完成！耗时：$([math]::Round($sw.Elapsed.TotalSeconds, 1)) 秒"

# 7. Rewrite hardcoded user-profile paths in JSON configs
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$oldProf = $sourceUserProfile.TrimEnd('\', '/')
$newProf = $TargetProfile.TrimEnd('\', '/')

if (-not [string]::IsNullOrWhiteSpace($oldProf) -and ($oldProf -ine $newProf)) {
    Write-Host ""
    Write-Info "检测到用户目录变化：$oldProf -> $newProf"
    Write-Info "正在自动修正 JSON 配置文件中的绝对路径..."

    $oldDoubleBS = $oldProf -replace '\\', '\\'
    $newDoubleBS = $newProf -replace '\\', '\\'
    $oldSlash    = $oldProf -replace '\\', '/'
    $newSlash    = $newProf -replace '\\', '/'
    $oldUriPath  = Convert-ProfileToFileUriPath $oldProf
    $newUriPath  = Convert-ProfileToFileUriPath $newProf

    $jsonFiles = New-Object System.Collections.Generic.List[string]
    foreach ($f in @("mcp_config.json", "config.json")) {
        $p = Join-Path $targetConfigDir $f
        if (Test-Path -LiteralPath $p) { $jsonFiles.Add($p) }
    }
    $projectsDir = Join-Path $targetConfigDir "projects"
    if (Test-Path -LiteralPath $projectsDir) {
        Get-ChildItem -LiteralPath $projectsDir -Filter "*.json" -File | ForEach-Object {
            $jsonFiles.Add($_.FullName)
        }
    }

    foreach ($jf in $jsonFiles) {
        $raw = [System.IO.File]::ReadAllText($jf, [System.Text.Encoding]::UTF8)
        $updated = $raw
        $updated = Replace-LiteralCaseInsensitive $updated $oldDoubleBS $newDoubleBS
        $updated = Replace-LiteralCaseInsensitive $updated $oldProf     $newProf
        $updated = Replace-LiteralCaseInsensitive $updated $oldSlash    $newSlash
        $updated = Replace-LiteralCaseInsensitive $updated $oldUriPath  $newUriPath

        if ($updated -ne $raw) {
            [System.IO.File]::WriteAllText($jf, $updated, $utf8NoBom)
            Write-Ok "已更新路径：$(Split-Path -Leaf $jf)"
        }
    }
} else {
    Write-Info "用户目录与旧电脑一致（$newProf），无需替换用户路径。"
}

# 8. Auto-fix missing MCP executable paths (python/node/uvx) on the new machine
$mcpConfigPath = Join-Path $targetConfigDir "mcp_config.json"
$missingMcpBins = New-Object System.Collections.Generic.List[string]

if (Test-Path -LiteralPath $mcpConfigPath) {
    Write-Host ""
    Write-Info "正在检查 mcp_config.json 中的本地 MCP 启动命令..."
    try {
        $mcpObj = [System.IO.File]::ReadAllText($mcpConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $mcpChanged = $false

        if ($mcpObj.mcpServers) {
            foreach ($prop in $mcpObj.mcpServers.PSObject.Properties) {
                $srvName = $prop.Name
                $srvVal  = $prop.Value
                if ($srvVal.PSObject.Properties.Name -contains "command" -and -not [string]::IsNullOrWhiteSpace($srvVal.command)) {
                    $cmdPath = [string]$srvVal.command
                    if (Test-Path -LiteralPath $cmdPath) {
                        Write-Ok "MCP [$srvName] 命令可用：$cmdPath"
                    } else {
                        $resolved = Resolve-NewExecutable $cmdPath $TargetProfile
                        if ($resolved) {
                            $srvVal.command = $resolved
                            $mcpChanged = $true
                            Write-Ok "MCP [$srvName] 自动修正命令路径：$cmdPath -> $resolved"
                        } else {
                            $leaf = Split-Path -Leaf $cmdPath
                            $missingMcpBins.Add("$srvName ($leaf)")
                            Write-Warn "MCP [$srvName] 找不到可执行文件：$cmdPath（请在新电脑安装 $leaf）"
                        }
                    }
                }
            }
        }

        if ($mcpChanged) {
            $newMcpJson = $mcpObj | ConvertTo-Json -Depth 10
            [System.IO.File]::WriteAllText($mcpConfigPath, $newMcpJson, $utf8NoBom)
            Write-Ok "已保存修正后的 mcp_config.json"
        }
    } catch {
        Write-Warn "解析 mcp_config.json 时出现异常，跳过自动修正命令：$($_.Exception.Message)"
    }
}

# 9. Post-restore environment & auth checklist
Write-Host ""
Write-Host "================ 新电脑环境体检清单 ================" -ForegroundColor Cyan

$py = Get-Command python -ErrorAction SilentlyContinue
if ($py) {
    Write-Ok "Python 已安装：$($py.Source)"
    $pyCheck = & $py.Source -c "import mcp; print('OK')" 2>$null
    if ($LASTEXITCODE -eq 0 -and $pyCheck -eq "OK") {
        Write-Ok "Python MCP SDK 依赖已就绪（mcp）"
    } else {
        Write-Warn "如您配置了自定义 Python MCP Server，可按需运行：pip install mcp"
    }
} else {
    Write-Warn "未检测到 Python（若您配置了基于 Python 的本地 MCP Server，请安装 Python 3.10+）"
}

$nd = Get-Command node -ErrorAction SilentlyContinue
if ($nd) {
    Write-Ok "Node.js 已安装：$($nd.Source)"
} else {
    Write-Warn "未检测到 Node.js（若您配置了基于 Node.js/npx 的 MCP Server，请安装 Node.js 18+）"
}

$uvx = Get-Command uvx -ErrorAction SilentlyContinue
if ($uvx) {
    Write-Ok "uvx 已安装：$($uvx.Source)"
} else {
    Write-Warn "未检测到 uvx（若您配置了基于 uvx 的 MCP Server，可运行 pip install uv 安装）"
}

$adcPath = Join-Path $env:APPDATA "gcloud\application_default_credentials.json"
if (Test-Path -LiteralPath $adcPath) {
    Write-Ok "检测到 GCP 本地 ADC 凭证：$adcPath"
} else {
    Write-Info "未检测到 GCP 本地 ADC 凭证（如您使用了基于 Google Cloud ADC 的 MCP，请执行 gcloud auth application-default login）"
}

Write-Host ""
Write-Host "---------------- 最后一步提醒 ----------------" -ForegroundColor Cyan
Write-Host "1. 启动 AGY，确认侧边栏会话、Skills、Plugins、MCP 列表均已加载。" -ForegroundColor White
Write-Host "2. 在 AGY 的 Plugins 面板重新登录需要 OAuth 的插件（如 gmail、cloudflare 等）。" -ForegroundColor White
Write-Host "3. 如果有项目代码从旧电脑迁到不同盘符/路径，在 AGY 重新打开对应项目文件夹即可。" -ForegroundColor White
Write-Host "==============================================" -ForegroundColor Cyan
Write-Host ""
