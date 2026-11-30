<#
.SYNOPSIS
    AI_Portable Windows Launcher (Zero-Trace, Hardware-Adaptive, Zero-Duplication APE)
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet("server", "chat", "cli")]
    [string]$Mode = "server",
    [string]$ModelFilter = "",
    [int]$Port = 8080,
    [switch]$Lan,
    [switch]$Headless,
    [string]$Ctx = "auto",
    [string]$Threads = "auto",
    [ValidateSet("auto", "disable", "nvidia", "amd")]
    [string]$Gpu = "auto",
    [switch]$NoSandbox,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ModelsDir = Join-Path $ScriptDir "models"
$ConfigFile = Join-Path $ScriptDir "config\defaults.env"

# Load defaults.env if present
$Defaults = @{}
if (Test-Path $ConfigFile) {
    Get-Content $ConfigFile | ForEach-Object {
        if ($_ -match '^\s*([A-Z0-9_]+)="([^"]*)"') {
            $Defaults[$matches[1]] = $matches[2]
        }
    }
}

$BindHost = if ($Lan) { "0.0.0.0" } elseif ($Defaults.ContainsKey("AI_HOST")) { $Defaults["AI_HOST"] } else { "127.0.0.1" }
if (-not $PSBoundParameters.ContainsKey("Port") -and $Defaults.ContainsKey("AI_PORT")) {
    $Port = [int]$Defaults["AI_PORT"]
}

# Discover model binary
$Models = Get-ChildItem -Path $ModelsDir -Filter "*.llamafile.exe" -File | Where-Object {
    if ($ModelFilter) { $_.Name -like "*$ModelFilter*" } else { $true }
}
if (-not $Models -or $Models.Count -eq 0) {
    Write-Error "No .llamafile.exe model found in $ModelsDir"
    exit 1
}
$ModelBin = $Models[0].FullName

# Detect physical cores
if ($Threads -eq "auto") {
    try {
        $Threads = (Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfCores -Sum).Sum
        if (-not $Threads -or $Threads -lt 1) { $Threads = 4 }
    } catch {
        $Threads = 4
    }
}

# Detect free RAM for context sizing
if ($Ctx -eq "auto") {
    try {
        $FreeKB = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory
        $FreeMiB = [math]::Floor($FreeKB / 1024)
        if ($FreeMiB -lt 3500) { $Ctx = "2048" }
        elseif ($FreeMiB -lt 5500) { $Ctx = "4096" }
        else { $Ctx = "8192" }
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
} else {
    $HasNvidia = $null -ne (Get-Command nvidia-smi -ErrorAction SilentlyContinue)
    if ($HasNvidia) {
        $GpuArgs = @("--gpu", "nvidia", "-ngl", "999")
    } else {
        $GpuArgs = @("--gpu", "disable", "-ngl", "0", "--nocompile")
    }
}

# Build execution arguments
$ArgsList = @()
$ArgsList += $GpuArgs
if (-not $NoSandbox) { $ArgsList += "--log-disable" }
$ArgsList += @("-t", "$Threads", "-tb", "$Threads", "-c", "$Ctx")

$PromptRel = if ($Defaults.ContainsKey("AI_SYSTEM_PROMPT")) { $Defaults["AI_SYSTEM_PROMPT"] } else { "config\system_prompts\systems_engineer.txt" }
$PromptPath = Join-Path $ScriptDir $PromptRel
$ServerPromptPath = Join-Path $ScriptDir "config\system_prompts\systems_engineer.json"

switch ($Mode) {
    "server" {
        $ArgsList += @("--server", "--host", $BindHost, "--port", "$Port")
        if ($Headless) { $ArgsList += "--nobrowser" }
        if (Test-Path $ServerPromptPath) { $ArgsList += @("--system-prompt-file", $ServerPromptPath) }
        Write-Host "AI_Portable [server] -> http://${BindHost}:${Port} (threads=$Threads, ctx=$Ctx)"
    }
    "chat" {
        $ArgsList += "--chat"
        if (Test-Path $PromptPath) { $ArgsList += @("-f", $PromptPath) }
    }
    "cli" {
        $ArgsList += "--cli"
    }
}

if ($ExtraArgs) {
    $ArgsList += $ExtraArgs
}

# Ephemeral zero-trace sandbox
$SandboxDir = $null
$OrigUserProfile = $env:USERPROFILE
$OrigLocalAppData = $env:LOCALAPPDATA
try {
    if (-not $NoSandbox) {
        $SandboxDir = Join-Path $env:TEMP ("ai_portable_" + $PID)
        New-Item -ItemType Directory -Path $SandboxDir -Force | Out-Null
        $env:USERPROFILE = $SandboxDir
        $env:LOCALAPPDATA = $SandboxDir
    }
    & $ModelBin @ArgsList
    exit $LASTEXITCODE
} finally {
    $env:USERPROFILE = $OrigUserProfile
    $env:LOCALAPPDATA = $OrigLocalAppData
    if ($SandboxDir -and (Test-Path $SandboxDir)) {
        Remove-Item -Path $SandboxDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
