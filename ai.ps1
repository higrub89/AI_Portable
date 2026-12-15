<#
.SYNOPSIS
    AI_Portable Windows PowerShell Launcher (Ephemeral Sandbox, Hardware-Adaptive, Single APE)
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet("server", "chat", "cli")]
    [string]$Mode = "",
    [string]$ModelFilter = "",
    [int]$Port = 0,
    [switch]$Lan,
    [switch]$Headless,
    [string]$Ctx = "",
    [string]$Threads = "",
    [ValidateSet("", "auto", "disable", "nvidia", "amd")]
    [string]$Gpu = "",
    [string]$Profile = "",
    [string]$Prompt = "",
    [string]$Ui = "",
    [switch]$NoSandbox,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ModelsDir = Join-Path $ScriptDir "models"
$ConfigFile = Join-Path $ScriptDir "config\defaults.env"

# Load defaults.env if present (same keys as ai.sh and ai.bat)
$Defaults = @{
    "AI_HOST"          = "127.0.0.1"
    "AI_PORT"          = "8080"
    "AI_DEFAULT_MODE"  = "server"
    "AI_GPU_MODE"      = "auto"
    "AI_CTX_SIZE"      = "auto"
    "AI_THREADS"       = "auto"
    "AI_ZERO_TRACE"    = "1"
    "AI_OPEN_BROWSER"  = "auto"
    "AI_PROFILE"       = "none"
    "AI_SYSTEM_PROMPT" = ""
    "AI_WEB_PATH"      = "web"
}
if (Test-Path $ConfigFile) {
    Get-Content -Encoding UTF8 $ConfigFile | ForEach-Object {
        $line = $_.Trim()
        if ($line -and -not $line.StartsWith("#")) {
            if ($line -match '^([A-Z0-9_]+)="([^"]*)"$' -or $line -match "^([A-Z0-9_]+)='([^']*)'$" -or $line -match '^([A-Z0-9_]+)=([^\s#]+)$') {
                $Defaults[$matches[1]] = $matches[2]
            }
        }
    }
}

# Resolve effective configuration (CLI parameter overrides defaults.env)
if (-not $PSBoundParameters.ContainsKey("Mode") -or -not $Mode) {
    $Mode = $Defaults["AI_DEFAULT_MODE"]
}
if ($Mode -notin @("server", "chat", "cli")) {
    Write-Error "Invalid mode: $Mode"
    exit 1
}

$BindHost = if ($Lan) { "0.0.0.0" } else { $Defaults["AI_HOST"] }

if (-not $PSBoundParameters.ContainsKey("Port") -or $Port -le 0) {
    $Port = [int]$Defaults["AI_PORT"]
}

if (-not $PSBoundParameters.ContainsKey("Ctx") -or -not $Ctx) {
    $Ctx = $Defaults["AI_CTX_SIZE"]
}

if (-not $PSBoundParameters.ContainsKey("Threads") -or -not $Threads) {
    $Threads = $Defaults["AI_THREADS"]
}

if (-not $PSBoundParameters.ContainsKey("Gpu") -or -not $Gpu) {
    $Gpu = $Defaults["AI_GPU_MODE"]
}

$ZeroTrace = if ($NoSandbox) { "0" } else { $Defaults["AI_ZERO_TRACE"] }

# Resolve browser auto-open: "auto" defaults to --nobrowser on Windows to avoid explorer.exe warnings
$OpenBrowser = $Defaults["AI_OPEN_BROWSER"]
$UseHeadless = $false
if ($Headless) {
    $UseHeadless = $true
} elseif ($OpenBrowser -eq "0" -or $OpenBrowser -eq "auto") {
    $UseHeadless = $true
} elseif ($OpenBrowser -eq "1") {
    $UseHeadless = $false
} else {
    Write-Warning "Unknown AI_OPEN_BROWSER value '$OpenBrowser'; defaulting to headless"
    $UseHeadless = $true
}

# Discover model binary
$Models = @(Get-ChildItem -Path $ModelsDir -Filter "*.llamafile.exe" -File -ErrorAction SilentlyContinue | Where-Object {
    if ($ModelFilter) { $_.Name -like "*$ModelFilter*" } else { $true }
})
if ($Models.Count -eq 0) {
    Write-Error "No matching .llamafile.exe model found in $ModelsDir"
    exit 1
}

$ModelBin = $Models[0].FullName
if ($Models.Count -gt 1 -and -not [Console]::IsInputRedirected) {
    Write-Host "Multiple models found:"
    for ($i = 0; $i -lt $Models.Count; $i++) {
        Write-Host ("  [{0}] {1}" -f ($i + 1), $Models[$i].Name)
    }
    $choice = Read-Host ("Select model [1-{0}] (default 1)" -f $Models.Count)
    if ($choice) {
        $idx = 0
        if (-not [int]::TryParse($choice, [ref]$idx) -or $idx -lt 1 -or $idx -gt $Models.Count) {
            Write-Error "Invalid model selection: $choice"
            exit 1
        }
        $ModelBin = $Models[$idx - 1].FullName
    }
}

# Detect physical CPU cores
if ($Threads -eq "auto") {
    try {
        $phys = (Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfCores -Sum).Sum
        if ($phys -and $phys -ge 1) {
            $Threads = [string]$phys
        } else {
            $Threads = [string][math]::Max(1, [math]::Floor([Environment]::ProcessorCount / 2))
        }
    } catch {
        $Threads = [string][math]::Max(1, [math]::Floor([Environment]::ProcessorCount / 2))
    }
}

# Detect free RAM for context sizing
if ($Ctx -eq "auto") {
    try {
        $FreeKB = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory
        $FreeMiB = [math]::Floor($FreeKB / 1024)
        if ($FreeMiB -lt 3500) {
            Write-Warning "Low available RAM ($FreeMiB MiB). Limiting context to 2048 tokens."
            $Ctx = "2048"
        } elseif ($FreeMiB -lt 5500) {
            $Ctx = "4096"
        } else {
            $Ctx = "8192"
        }
    } catch {
        $Ctx = "4096"
    }
}

# Smart GPU detection
$GpuArgs = @()
if ($Gpu -eq "disable") {
    $GpuArgs = @("--gpu", "disable", "-ngl", "0", "--nocompile")
} elseif ($Gpu -in @("nvidia", "amd")) {
    $GpuArgs = @("--gpu", $Gpu, "-ngl", "999")
} elseif ($Gpu -eq "auto") {
    $hasNvidia = $false
    if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
        try {
            & nvidia-smi -L 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { $hasNvidia = $true }
        } catch {
            $hasNvidia = $false
        }
    }
    $hasAmd = $false
    if (-not $hasNvidia -and (Get-Command hipinfo -ErrorAction SilentlyContinue)) {
        $hasAmd = $true
    }
    if ($hasNvidia) {
        $GpuArgs = @("--gpu", "nvidia", "-ngl", "999")
    } elseif ($hasAmd) {
        $GpuArgs = @("--gpu", "amd", "-ngl", "999")
    } else {
        $GpuArgs = @("--gpu", "disable", "-ngl", "0", "--nocompile")
    }
} else {
    Write-Error "Invalid -Gpu mode: $Gpu"
    exit 1
}

# Port collision check in server mode (PORT .. PORT+19)
function Test-TcpPortBusy([int]$TestPort) {
    try {
        $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
        foreach ($ep in $listeners) {
            if ($ep.Port -eq $TestPort) { return $true }
        }
    } catch {
        return $false
    }
    return $false
}

if ($Mode -eq "server") {
    $StartPort = $Port
    $MaxPort = $StartPort + 19
    while (Test-TcpPortBusy $Port) {
        Write-Warning "Port $Port is already in use, trying $($Port + 1)..."
        $Port++
        if ($Port -gt $MaxPort) {
            Write-Error "No free ports found in range $StartPort-$MaxPort"
            exit 1
        }
    }
}

# Resolve system prompt (single .txt source of truth)
# Precedence: -Prompt > -Profile > AI_SYSTEM_PROMPT > AI_PROFILE
function Resolve-PromptPath([string]$RelOrAbs) {
    if ([System.IO.Path]::IsPathRooted($RelOrAbs)) {
        return $RelOrAbs
    }
    return (Join-Path $ScriptDir ($RelOrAbs -replace '/', '\'))
}

$ExplicitPrompt = $PSBoundParameters.ContainsKey("Prompt")
$ExplicitProfile = $PSBoundParameters.ContainsKey("Profile")
$PromptPath = ""

if ($ExplicitPrompt) {
    if ($Prompt -and $Prompt -ne "none") {
        if (Test-Path $Prompt) {
            $PromptPath = (Resolve-Path $Prompt).Path
        } else {
            $cand = Resolve-PromptPath $Prompt
            if (Test-Path $cand) { $PromptPath = $cand }
            else { Write-Error "Prompt file not found: $Prompt"; exit 1 }
        }
    }
} elseif ($ExplicitProfile) {
    if ($Profile -and $Profile -ne "none") {
        $cand = Join-Path $ScriptDir ("config\system_prompts\" + $Profile + ".txt")
        if (-not (Test-Path $cand)) { Write-Error "Profile prompt not found: $cand"; exit 1 }
        $PromptPath = $cand
    }
} elseif ($Defaults["AI_SYSTEM_PROMPT"] -and $Defaults["AI_SYSTEM_PROMPT"] -ne "none") {
    $cand = Resolve-PromptPath $Defaults["AI_SYSTEM_PROMPT"]
    if (-not (Test-Path $cand)) { Write-Error "Configured AI_SYSTEM_PROMPT not found: $cand"; exit 1 }
    $PromptPath = $cand
} elseif ($Defaults["AI_PROFILE"] -and $Defaults["AI_PROFILE"] -ne "none") {
    $cand = Join-Path $ScriptDir ("config\system_prompts\" + $Defaults["AI_PROFILE"] + ".txt")
    if (-not (Test-Path $cand)) { Write-Error "Configured AI_PROFILE not found: $cand"; exit 1 }
    $PromptPath = $cand
}

# Ephemeral sandbox + optional generated JSON prompt
$SandboxDir = $null
$TmpPromptJson = $null
$OrigUserProfile = $env:USERPROFILE
$OrigLocalAppData = $env:LOCALAPPDATA
$OrigHome = $env:HOME
$OrigXdgCache = $env:XDG_CACHE_HOME

try {
    if ($ZeroTrace -eq "1") {
        $SandboxDir = Join-Path $env:TEMP ("ai_portable_" + $PID + "_" + (Get-Random))
        New-Item -ItemType Directory -Path $SandboxDir -Force | Out-Null
        $env:USERPROFILE = $SandboxDir
        $env:LOCALAPPDATA = $SandboxDir
        $env:HOME = $SandboxDir
        $env:XDG_CACHE_HOME = Join-Path $SandboxDir ".cache"
    }

    # Build execution arguments
    $ArgsList = @()
    $ArgsList += $GpuArgs
    if ($ZeroTrace -eq "1") { $ArgsList += "--log-disable" }
    $ArgsList += @("-t", "$Threads", "-tb", "$Threads", "-c", "$Ctx")

    switch ($Mode) {
        "server" {
            if ($BindHost -eq "0.0.0.0") {
                Write-Warning "SECURITY: Binding to 0.0.0.0 exposes the HTTP API and Web UI to your network WITHOUT authentication (llamafile 0.9.2 has no --api-key). Use only on trusted networks."
            }
            $ArgsList += @("--server", "--host", $BindHost, "--port", "$Port")
            if ($UseHeadless) { $ArgsList += "--nobrowser" }
            $ExplicitUi = $PSBoundParameters.ContainsKey("Ui")
            $WebUi = if ($ExplicitUi) { $Ui } else { $Defaults["AI_WEB_PATH"] }
            if ($WebUi -and $WebUi -ne "builtin" -and $WebUi -ne "none") {
                $ResolvedWebUi = Resolve-PromptPath $WebUi
                if (Test-Path -Path $ResolvedWebUi -PathType Container) {
                    $ArgsList += @("--path", $ResolvedWebUi)
                } elseif ($ExplicitUi) {
                    Write-Error "Web UI directory not found: $ResolvedWebUi"
                    exit 1
                } else {
                    Write-Warning "Configured AI_WEB_PATH not found ($ResolvedWebUi); falling back to built-in UI"
                }
            }
            if ($PromptPath) {
                if ($PromptPath.EndsWith(".json", [System.StringComparison]::OrdinalIgnoreCase)) {
                    $ServerPromptPath = $PromptPath
                } else {
                    $PromptText = [System.IO.File]::ReadAllText($PromptPath, [System.Text.UTF8Encoding]::new($false))
                    $PromptText = ($PromptText -replace "`r`n", "`n").TrimEnd("`n")
                    $JsonObj = @{ prompt = $PromptText } | ConvertTo-Json -Compress
                    if ($SandboxDir) {
                        $TmpPromptJson = Join-Path $SandboxDir "system_prompt.json"
                    } else {
                        $TmpPromptJson = Join-Path $env:TEMP ("ai_portable_prompt_" + $PID + "_" + (Get-Random) + ".json")
                    }
                    [System.IO.File]::WriteAllText($TmpPromptJson, $JsonObj, [System.Text.UTF8Encoding]::new($false))
                    $ServerPromptPath = $TmpPromptJson
                }
                $ArgsList += @("--system-prompt-file", $ServerPromptPath)
            }
            Write-Host "AI_Portable [server] -> http://${BindHost}:${Port} (threads=$Threads, ctx=$Ctx, zero_trace=$ZeroTrace)"
        }
        "chat" {
            $ArgsList += "--chat"
            if ($PromptPath) { $ArgsList += @("-f", $PromptPath) }
            Write-Host "AI_Portable [chat] -> model=$(Split-Path -Leaf $ModelBin) (threads=$Threads, ctx=$Ctx, zero_trace=$ZeroTrace)"
        }
        "cli" {
            $ArgsList += "--cli"
            if (($ExplicitPrompt -or $ExplicitProfile) -and $PromptPath) {
                $ArgsList += @("-f", $PromptPath)
            }
        }
    }

    if ($ExtraArgs) {
        $ArgsList += $ExtraArgs
    }

    & $ModelBin @ArgsList
    exit $LASTEXITCODE
} finally {
    $env:USERPROFILE = $OrigUserProfile
    $env:LOCALAPPDATA = $OrigLocalAppData
    if ($null -eq $OrigHome) { Remove-Item Env:HOME -ErrorAction SilentlyContinue } else { $env:HOME = $OrigHome }
    if ($null -eq $OrigXdgCache) { Remove-Item Env:XDG_CACHE_HOME -ErrorAction SilentlyContinue } else { $env:XDG_CACHE_HOME = $OrigXdgCache }
    if ($TmpPromptJson -and (Test-Path $TmpPromptJson)) {
        Remove-Item -Path $TmpPromptJson -Force -ErrorAction SilentlyContinue
    }
    if ($SandboxDir -and (Test-Path $SandboxDir)) {
        Remove-Item -Path $SandboxDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
