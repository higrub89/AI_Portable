<#
.SYNOPSIS
    Automated DAM (PROG & PSP) Java 21 benchmark runner against AI_Portable local server.
#>
[CmdletBinding()]
param(
    [string]$Profile = "java_dam",
    [string]$ModelFilter = "",
    [int]$Port = 18085,
    [double]$Temperature = 0.1,
    [int]$MaxTokens = 1024,
    [int]$TimeoutSec = 15,
    [string]$ApiUrl = "",
    [switch]$SaveReport
)

$ErrorActionPreference = "Stop"
$BenchDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoDir = Split-Path -Parent (Split-Path -Parent $BenchDir)
$CasesFile = Join-Path $BenchDir "cases.json"
$TestsDir = Join-Path $BenchDir "tests"

# Resolve JDK 21 tools explicitly (avoiding Machine PATH JRE 8u111 collision)
if ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME "bin\javac.exe"))) {
    $JavacExe = Join-Path $env:JAVA_HOME "bin\javac.exe"
    $JavaExe  = Join-Path $env:JAVA_HOME "bin\java.exe"
} else {
    $JavacExe = "javac21"
    $JavaExe  = "java21"
}

function Extract-JavaCode([string]$Content) {
    if (-not $Content) { return "" }
    # 1. Prefer fenced ```java ... ``` or ``` ... ``` block
    $m = [regex]::Match($Content, '```(?:java)?\s*\r?\n([\s\S]*?)```', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($m.Success) {
        return $m.Groups[1].Value.Trim()
    }
    # 2. Fallback: raw code starting from first import/public class
    $idx = $Content.IndexOf("import ")
    $clsIdx = $Content.IndexOf("public class ")
    if ($idx -lt 0 -or ($clsIdx -ge 0 -and $clsIdx -lt $idx)) { $idx = $clsIdx }
    if ($idx -ge 0) {
        return $Content.Substring($idx).Trim()
    }
    return $Content.Trim()
}

$ServerProc = $null
$UseManagedServer = [string]::IsNullOrWhiteSpace($ApiUrl)
if ($UseManagedServer) {
    $BaseUrl = "http://127.0.0.1:$Port"
    $ApiUrl = "$BaseUrl/v1/chat/completions"
} else {
    $BaseUrl = $ApiUrl -replace '/v1/chat/completions$', ''
}

$Cases = Get-Content -Raw -Encoding UTF8 $CasesFile | ConvertFrom-Json
$Results = @()
$TmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("ai_dam_bench_" + $PID + "_" + (Get-Random))
New-Item -ItemType Directory -Path $TmpRoot -Force | Out-Null

try {
    if ($UseManagedServer) {
        $modelInfo = if ($ModelFilter) { ", model=$ModelFilter" } else { "" }
        Write-Host "Starting AI_Portable server (profile=$Profile$modelInfo, port=$Port)..."
        $Launcher = Join-Path $RepoDir "ai.ps1"
        $ServerLogOut = Join-Path $TmpRoot "server_out.log"
        $ServerLogErr = Join-Path $TmpRoot "server_err.log"
        $LauncherArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $Launcher, "-Mode", "server", "-Profile", $Profile, "-Port", "$Port", "-Headless", "-Ui", "builtin")
        if ($ModelFilter) {
            $LauncherArgs += @("-ModelFilter", $ModelFilter)
        }
        $ServerProc = Start-Process -FilePath "pwsh" `
            -ArgumentList $LauncherArgs `
            -RedirectStandardOutput $ServerLogOut -RedirectStandardError $ServerLogErr -PassThru -WindowStyle Hidden

        $Ready = $false
        for ($i = 0; $i -lt 60; $i++) {
            if ($ServerProc.HasExited) {
                $errText = if (Test-Path $ServerLogErr) { Get-Content -Raw $ServerLogErr } else { "" }
                throw "Server exited prematurely (code $($ServerProc.ExitCode)): $errText"
            }
            try {
                $h = Invoke-WebRequest -Uri "$BaseUrl/health" -TimeoutSec 2 -UseBasicParsing -ErrorAction Stop
                if ($h.StatusCode -eq 200) { $Ready = $true; break }
            } catch {
                Start-Sleep -Seconds 1
            }
        }
        if (-not $Ready) {
            throw "Timed out waiting for llamafile server on $BaseUrl/health"
        }
        Write-Host "Server is ready.`n"
    }

    foreach ($c in $Cases) {
        Write-Host ("[{0}] {1} - {2} ..." -f $c.subject, $c.id, $c.title)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $status = "FAIL"
        $detail = ""

        $caseDir = Join-Path $TmpRoot $c.id
        New-Item -ItemType Directory -Path $caseDir -Force | Out-Null

        try {
            $bodyObj = @{
                model       = "local"
                temperature = $Temperature
                max_tokens  = $MaxTokens
                stream      = $false
                messages    = @(
                    @{ role = "user"; content = $c.prompt }
                )
            }
            $jsonBody = $bodyObj | ConvertTo-Json -Depth 5
            $resp = Invoke-RestMethod -Uri $ApiUrl -Method Post -ContentType "application/json; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes($jsonBody)) -TimeoutSec 120

            $rawText = $resp.choices[0].message.content
            $code = Extract-JavaCode $rawText
            if (-not $code -or $code -notmatch 'class\s+Solucion\b') {
                $status = "FAIL_EXTRACT"
                $detail = "No 'class Solucion' found in model output."
            } else {
                $solFile = Join-Path $caseDir "Solucion.java"
                $testSrc = Join-Path $TestsDir ($c.testClass + ".java")
                $testDst = Join-Path $caseDir ($c.testClass + ".java")
                [System.IO.File]::WriteAllText($solFile, $code + "`n", [System.Text.UTF8Encoding]::new($false))
                Copy-Item $testSrc $testDst

                # Compile with JDK 21
                $compOut = & $JavacExe -encoding UTF-8 -d $caseDir $solFile $testDst 2>&1 | Out-String
                if ($LASTEXITCODE -ne 0) {
                    $status = "FAIL_COMPILE"
                    $cleanCompOut = $compOut.Replace($caseDir + [System.IO.Path]::DirectorySeparatorChar, "").Replace($TmpRoot + [System.IO.Path]::DirectorySeparatorChar, "")
                    $detail = ($cleanCompOut.Trim() -split "`r?`n" | Select-Object -First 4) -join " | "
                } else {
                    # Run test with timeout
                    $runPsi = [System.Diagnostics.ProcessStartInfo]::new()
                    $runPsi.FileName = $JavaExe
                    $runPsi.Arguments = "-cp `"$caseDir`" $($c.testClass)"
                    $runPsi.RedirectStandardOutput = $true
                    $runPsi.RedirectStandardError = $true
                    $runPsi.UseShellExecute = $false
                    $runPsi.CreateNoWindow = $true
                    $p = [System.Diagnostics.Process]::Start($runPsi)
                    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
                        try { $p.Kill($true) } catch {}
                        $status = "TIMEOUT"
                        $detail = "Test exceeded ${TimeoutSec}s (possible deadlock/hang)."
                    } else {
                        $stdout = $p.StandardOutput.ReadToEnd().Trim()
                        $stderr = $p.StandardError.ReadToEnd().Trim()
                        if ($p.ExitCode -eq 0) {
                            $status = "PASS"
                            $detail = $stdout
                        } else {
                            $status = "FAIL_TEST"
                            $detail = ($stderr -split "`r?`n" | Select-Object -First 3) -join " | "
                        }
                    }
                }
            }
        } catch {
            $status = "ERROR"
            $detail = $_.Exception.Message
        }

        $sw.Stop()
        $sec = [math]::Round($sw.Elapsed.TotalSeconds, 2)
        $color = if ($status -eq "PASS") { "Green" } else { "Red" }
        Write-Host ("  -> {0} ({1}s) {2}" -f $status, $sec, $detail) -ForegroundColor $color

        $Results += [pscustomobject]@{
            Id       = $c.id
            Subject  = $c.subject
            Status   = $status
            Seconds  = $sec
            Detail   = $detail
        }
    }
} finally {
    if ($ServerProc -and -not $ServerProc.HasExited) {
        Write-Host "`nStopping managed llamafile server..."
        try { Stop-Process -Id $ServerProc.Id -Force -ErrorAction SilentlyContinue } catch {}
        # Also ensure child llamafile.exe inside sandbox is cleaned if still alive
        Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like "*llamafile*" } | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path $TmpRoot) {
        Remove-Item -Path $TmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$Total = $Results.Count
$Passed = ($Results | Where-Object { $_.Status -eq "PASS" }).Count
$ProgPass = ($Results | Where-Object { $_.Subject -eq "PROG" -and $_.Status -eq "PASS" }).Count
$ProgTotal = ($Results | Where-Object { $_.Subject -eq "PROG" }).Count
$PspPass = ($Results | Where-Object { $_.Subject -eq "PSP" -and $_.Status -eq "PASS" }).Count
$PspTotal = ($Results | Where-Object { $_.Subject -eq "PSP" }).Count

Write-Host "`n=== Resumen DAM Benchmark (profile=$Profile) ==="
Write-Host ("PROG:  {0}/{1}" -f $ProgPass, $ProgTotal)
Write-Host ("PSP:   {0}/{1}" -f $PspPass, $PspTotal)
Write-Host ("TOTAL: {0}/{1}" -f $Passed, $Total)

if ($SaveReport) {
    $ReportPath = Join-Path $BenchDir "last_results.json"
    [System.IO.File]::WriteAllText($ReportPath, (($Results | ConvertTo-Json -Depth 4) + "`n"), [System.Text.UTF8Encoding]::new($false))
    Write-Host "Saved JSON report to $ReportPath"
}

if ($Passed -lt $Total) { exit 1 }
exit 0
