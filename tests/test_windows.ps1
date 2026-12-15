<#
.SYNOPSIS
    Automated parity and regression test suite for ai.ps1 and ai.bat on Windows.
#>
$ErrorActionPreference = "Stop"

$RepoDir = Split-Path -Parent $PSScriptRoot
$PassCount = 0
$FailCount = 0

function Pass([string]$Msg) {
    $script:PassCount++
    Write-Host "[PASS] $Msg"
}

function Fail([string]$Msg) {
    $script:FailCount++
    Write-Host "[FAIL] $Msg" -ForegroundColor Red
}

function Assert-Contains([string]$Haystack, [string]$Needle, [string]$Label) {
    if ($Haystack -like "*$Needle*") { Pass $Label }
    else { Fail "$Label (expected '$Needle' in '$Haystack')" }
}

function Assert-NotContains([string]$Haystack, [string]$Needle, [string]$Label) {
    if ($Haystack -like "*$Needle*") { Fail "$Label (did not expect '$Needle' in '$Haystack')" }
    else { Pass $Label }
}

$LongTemp = (Get-ChildItem -LiteralPath (Split-Path -Parent $env:TEMP) -Filter (Split-Path -Leaf $env:TEMP) -Directory).FullName
if (-not $LongTemp) { $LongTemp = $env:TEMP }
$TmpWork = Join-Path $LongTemp ("ai_portable_wintest_" + $PID + "_" + (Get-Random))
$WorkRepo = Join-Path $TmpWork "repo"
$CaptureArgs = Join-Path $TmpWork "args.txt"
$CapturePrompt = Join-Path $TmpWork "prompt.json"
$CaptureEnv = Join-Path $TmpWork "env.txt"

try {
    New-Item -ItemType Directory -Path (Join-Path $WorkRepo "models") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $WorkRepo "config\system_prompts") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $WorkRepo "web") -Force | Out-Null
    Copy-Item (Join-Path $RepoDir "ai.ps1") $WorkRepo
    Copy-Item (Join-Path $RepoDir "ai.bat") $WorkRepo
    Copy-Item (Join-Path $RepoDir "config\defaults.env") (Join-Path $WorkRepo "config")
    Copy-Item (Join-Path $RepoDir "config\system_prompts\*.txt") (Join-Path $WorkRepo "config\system_prompts")
    Copy-Item (Join-Path $RepoDir "web\*") (Join-Path $WorkRepo "web")

    # Compile a tiny native mock.llamafile.exe using built-in .NET C# compiler
    $Csc = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
    if (-not (Test-Path $Csc)) {
        $Csc = Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe"
    }
    if (-not (Test-Path $Csc)) {
        throw "Could not find csc.exe to build mock.llamafile.exe"
    }

    $MockCs = Join-Path $TmpWork "MockLlamafile.cs"
    $MockExe = Join-Path $WorkRepo "models\Mock-Model-3B.llamafile.exe"
    $CsCode = @'
using System;
using System.IO;
using System.Text;

class Program {
    static int Main(string[] args) {
        string captureArgs = Environment.GetEnvironmentVariable("MOCK_CAPTURE_ARGS");
        string capturePrompt = Environment.GetEnvironmentVariable("MOCK_CAPTURE_PROMPT");
        string captureEnv = Environment.GetEnvironmentVariable("MOCK_CAPTURE_ENV");
        if (!string.IsNullOrEmpty(captureArgs)) {
            File.WriteAllText(captureArgs, string.Join(" ", args), new UTF8Encoding(false));
        }
        if (!string.IsNullOrEmpty(captureEnv)) {
            string envText = "USERPROFILE=" + Environment.GetEnvironmentVariable("USERPROFILE") + "\n"
                           + "LOCALAPPDATA=" + Environment.GetEnvironmentVariable("LOCALAPPDATA") + "\n"
                           + "HOME=" + Environment.GetEnvironmentVariable("HOME") + "\n";
            File.WriteAllText(captureEnv, envText, new UTF8Encoding(false));
        }
        if (!string.IsNullOrEmpty(capturePrompt) && File.Exists(capturePrompt)) {
            File.Delete(capturePrompt);
        }
        for (int i = 0; i < args.Length - 1; i++) {
            if (args[i] == "--system-prompt-file" && File.Exists(args[i + 1]) && !string.IsNullOrEmpty(capturePrompt)) {
                File.Copy(args[i + 1], capturePrompt, true);
            }
        }
        return 0;
    }
}
'@
    [System.IO.File]::WriteAllText($MockCs, $CsCode, [System.Text.UTF8Encoding]::new($false))
    & $Csc /nologo /out:$MockExe $MockCs | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $MockExe)) {
        throw "Failed to compile mock.llamafile.exe"
    }

    $env:MOCK_CAPTURE_ARGS = $CaptureArgs
    $env:MOCK_CAPTURE_PROMPT = $CapturePrompt
    $env:MOCK_CAPTURE_ENV = $CaptureEnv
    $env:AI_NO_PAUSE = "1"

    $ExpectedPhysCores = (Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfCores -Sum).Sum
    if (-not $ExpectedPhysCores -or $ExpectedPhysCores -lt 1) {
        $ExpectedPhysCores = [math]::Max(1, [math]::Floor([Environment]::ProcessorCount / 2))
    }

    Write-Host "=== 1. Default server mode parity (ai.ps1 vs ai.bat) ==="
    & (Join-Path $WorkRepo "ai.ps1") -Gpu disable | Out-Null
    $psArgs = Get-Content -Raw $CaptureArgs
    $psEnv = Get-Content -Raw $CaptureEnv

    cmd.exe /c "`"$WorkRepo\ai.bat`" --gpu disable" | Out-Null
    $batArgs = Get-Content -Raw $CaptureArgs
    $batEnv = Get-Content -Raw $CaptureEnv

    Assert-Contains $psArgs "--server --host 127.0.0.1 --port 8080 --nobrowser" "ai.ps1 default server + auto headless on Windows"
    Assert-Contains $batArgs "--server --host 127.0.0.1 --port 8080 --nobrowser" "ai.bat default server + auto headless on Windows"
    Assert-Contains $psArgs "-t $ExpectedPhysCores -tb $ExpectedPhysCores" "ai.ps1 uses physical cores ($ExpectedPhysCores)"
    Assert-Contains $batArgs "-t $ExpectedPhysCores -tb $ExpectedPhysCores" "ai.bat uses physical cores ($ExpectedPhysCores)"
    Assert-NotContains $psArgs "--system-prompt-file" "ai.ps1 AI_PROFILE=none omits --system-prompt-file"
    Assert-NotContains $batArgs "--system-prompt-file" "ai.bat AI_PROFILE=none omits --system-prompt-file"
    Assert-Contains $psArgs "--path $WorkRepo\web" "ai.ps1 default server passes --path web"
    Assert-Contains $batArgs "--path $WorkRepo\web" "ai.bat default server passes --path web"

    if ($psArgs -eq $batArgs) { Pass "ai.ps1 and ai.bat produce IDENTICAL default command lines" }
    else { Fail "Launcher parity mismatch:`n  ps1: $psArgs`n  bat: $batArgs" }

    # Verify sandbox dirs were cleaned up
    $psSandbox = (($psEnv -split "`n") | Where-Object { $_ -like "USERPROFILE=*" }) -replace "^USERPROFILE=", ""
    $batSandbox = (($batEnv -split "`n") | Where-Object { $_ -like "USERPROFILE=*" }) -replace "^USERPROFILE=", ""
    if ($psSandbox -and -not (Test-Path $psSandbox)) { Pass "ai.ps1 sandbox cleaned up" } else { Fail "ai.ps1 sandbox leaked: $psSandbox" }
    if ($batSandbox -and -not (Test-Path $batSandbox)) { Pass "ai.bat sandbox cleaned up" } else { Fail "ai.bat sandbox leaked: $batSandbox" }

    Write-Host "=== 2. Full defaults.env parity (including AI_PROFILE=java_dam -> ephemeral JSON) ==="
    $CustomEnv = @"
AI_HOST="127.0.0.1"
AI_PORT="9234"
AI_DEFAULT_MODE="server"
AI_GPU_MODE="disable"
AI_CTX_SIZE="2048"
AI_THREADS="2"
AI_ZERO_TRACE="0"
AI_OPEN_BROWSER="1"
AI_PROFILE="java_dam"
AI_SYSTEM_PROMPT=""
"@
    [System.IO.File]::WriteAllText((Join-Path $WorkRepo "config\defaults.env"), $CustomEnv, [System.Text.UTF8Encoding]::new($false))
    $ExpectedJavaPrompt = ([System.IO.File]::ReadAllText((Join-Path $WorkRepo "config\system_prompts\java_dam.txt"), [System.Text.UTF8Encoding]::new($false)) -replace "`r`n", "`n").TrimEnd("`n")

    & (Join-Path $WorkRepo "ai.ps1") | Out-Null
    $psArgs = Get-Content -Raw $CaptureArgs
    $psPromptJson = Get-Content -Raw -Encoding UTF8 $CapturePrompt | ConvertFrom-Json
    Assert-Contains $psArgs "--port 9234" "ai.ps1 reads AI_PORT from defaults.env"
    Assert-Contains $psArgs "-t 2 -tb 2 -c 2048" "ai.ps1 reads AI_THREADS and AI_CTX_SIZE from defaults.env"
    Assert-NotContains $psArgs "--log-disable" "ai.ps1 reads AI_ZERO_TRACE=0 from defaults.env"
    Assert-NotContains $psArgs "--nobrowser" "ai.ps1 reads AI_OPEN_BROWSER=1 from defaults.env"
    if ($psPromptJson.prompt -eq $ExpectedJavaPrompt) { Pass "ai.ps1 converts java_dam.txt to exact UTF-8 JSON" } else { Fail "ai.ps1 JSON prompt mismatch" }

    cmd.exe /c "`"$WorkRepo\ai.bat`"" | Out-Null
    $batArgs = Get-Content -Raw $CaptureArgs
    $batPromptJson = Get-Content -Raw -Encoding UTF8 $CapturePrompt | ConvertFrom-Json
    Assert-Contains $batArgs "--port 9234" "ai.bat reads AI_PORT from defaults.env"
    Assert-Contains $batArgs "-t 2 -tb 2 -c 2048" "ai.bat reads AI_THREADS and AI_CTX_SIZE from defaults.env"
    Assert-NotContains $batArgs "--log-disable" "ai.bat reads AI_ZERO_TRACE=0 from defaults.env"
    Assert-NotContains $batArgs "--nobrowser" "ai.bat reads AI_OPEN_BROWSER=1 from defaults.env"
    if ($batPromptJson.prompt -eq $ExpectedJavaPrompt) { Pass "ai.bat converts java_dam.txt to exact UTF-8 JSON" } else { Fail "ai.bat JSON prompt mismatch" }

    # Restore defaults.env
    Copy-Item (Join-Path $RepoDir "config\defaults.env") (Join-Path $WorkRepo "config\defaults.env") -Force

    Write-Host "=== 3. --lan security warning & port fallback above 8099 ==="
    $psLanOut = & (Join-Path $WorkRepo "ai.ps1") -Mode server -Lan -Gpu disable -Threads 2 -Ctx 2048 3>&1 | Out-String
    $psArgs = Get-Content -Raw $CaptureArgs
    Assert-Contains $psArgs "--host 0.0.0.0" "ai.ps1 -Lan binds 0.0.0.0"
    Assert-Contains $psLanOut "WITHOUT authentication" "ai.ps1 -Lan emits security warning"

    $batLanOut = cmd.exe /c "`"$WorkRepo\ai.bat`" server --lan --gpu disable --threads 2 --ctx 2048 2>&1" | Out-String
    $batArgs = Get-Content -Raw $CaptureArgs
    Assert-Contains $batArgs "--host 0.0.0.0" "ai.bat --lan binds 0.0.0.0"
    Assert-Contains $batLanOut "WITHOUT authentication" "ai.bat --lan emits security warning"

    # Port busy test on 19150 -> expect 19151
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 19150)
    $listener.Start()
    try {
        & (Join-Path $WorkRepo "ai.ps1") -Mode server -Port 19150 -Gpu disable -Threads 2 -Ctx 2048 3>$null | Out-Null
        Assert-Contains (Get-Content -Raw $CaptureArgs) "--port 19151" "ai.ps1 port fallback works above 8099 (19150 -> 19151)"

        cmd.exe /c "`"$WorkRepo\ai.bat`" server --port 19150 --gpu disable --threads 2 --ctx 2048 2>nul" | Out-Null
        Assert-Contains (Get-Content -Raw $CaptureArgs) "--port 19151" "ai.bat port fallback works above 8099 (19150 -> 19151)"
    } finally {
        $listener.Stop()
    }

    Write-Host "=== 4. chat and cli modes ==="
    & (Join-Path $WorkRepo "ai.ps1") -Mode chat -Profile systems_engineer -Gpu disable -Threads 2 -Ctx 2048 | Out-Null
    Assert-Contains (Get-Content -Raw $CaptureArgs) "--chat -f" "ai.ps1 chat passes -f prompt"

    cmd.exe /c "`"$WorkRepo\ai.bat`" chat --profile systems_engineer --gpu disable --threads 2 --ctx 2048" | Out-Null
    Assert-Contains (Get-Content -Raw $CaptureArgs) "--chat -f" "ai.bat chat passes -f prompt"

    cmd.exe /c "`"$WorkRepo\ai.bat`" cli --gpu disable --threads 2 --ctx 2048 -p hello" | Out-Null
    $batCli = Get-Content -Raw $CaptureArgs
    Assert-Contains $batCli "--cli -p hello" "ai.bat cli forwards passthrough args"
    Assert-NotContains $batCli "-f " "ai.bat cli omits -f unless explicitly requested"

    Write-Host "=== 5. Custom UI (--ui builtin override) ==="
    & (Join-Path $WorkRepo "ai.ps1") -Mode server -Ui builtin -Gpu disable -Threads 2 -Ctx 2048 3>$null | Out-Null
    Assert-NotContains (Get-Content -Raw $CaptureArgs) "--path" "ai.ps1 -Ui builtin omits --path"

    cmd.exe /c "`"$WorkRepo\ai.bat`" server --ui builtin --gpu disable --threads 2 --ctx 2048 2>nul" | Out-Null
    Assert-NotContains (Get-Content -Raw $CaptureArgs) "--path" "ai.bat --ui builtin omits --path"
} finally {
    Remove-Item Env:MOCK_CAPTURE_ARGS, Env:MOCK_CAPTURE_PROMPT, Env:MOCK_CAPTURE_ENV, Env:AI_NO_PAUSE -ErrorAction SilentlyContinue
    if (Test-Path $TmpWork) {
        Remove-Item -Path $TmpWork -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "`nResults: $PassCount passed, $FailCount failed"
if ($FailCount -gt 0) { exit 1 }
exit 0
