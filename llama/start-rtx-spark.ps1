# rtx-spark fleet start - the Windows on ARM twin of start-rtx.sh
# usage: powershell -NoProfile -ExecutionPolicy Bypass -File start-rtx-spark.ps1
# each service logs to log-<name>.txt (stderr beside it as log-<name>.err) and
# leaves its pid in <name>.pid, like the bash machines' common.sh does

$ErrorActionPreference = "Stop"

$BASE_DIR   = Split-Path -Parent $MyInvocation.MyCommand.Path
$BIND_HOST  = "100.114.217.33"

$LLAMA_DIR    = Join-Path $BASE_DIR "llama.cpp"
$GGMCP_DIR    = Join-Path $BASE_DIR "ggmcp"
$KISS_MGR_DIR = Join-Path $BASE_DIR "kiss-manager"

function Start-Service {
    param(
        [string]$name,
        [string]$logName,
        [string]$exe,
        [string[]]$procArgs,
        [string]$cwd
    )

    if (-not (Test-Path $exe)) {
        Write-Host "[!] $exe not found. Run .\setup-rtx-spark.ps1 first"
        exit 1
    }

    if (-not (Test-Path $cwd)) {
        New-Item -ItemType Directory -Path $cwd | Out-Null
    }

    $log = Join-Path $BASE_DIR "$logName.txt"
    Write-Host "[+] Starting $name -> $log"

    $proc = Start-Process -FilePath $exe -ArgumentList $procArgs `
        -WorkingDirectory $cwd -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err"

    Set-Content -Path (Join-Path $BASE_DIR "$name.pid") -Value $proc.Id -NoNewline
}

& (Join-Path $BASE_DIR "stop-rtx-spark.ps1")
Start-Sleep -Seconds 1

$scratch = Join-Path $HOME "scratch"
if (-not (Test-Path (Join-Path $scratch "README-MCP.md"))) {
    Write-Host "[+] Creating $scratch\README-MCP.md"
    @'
# MCP scratch

This directory is the working directory of the ggmcp server.

Use it to clone repositories, build, run, test and do any other temporary or
fleeting work an MCP session needs.
'@ | Set-Content -Path (Join-Path $scratch "README-MCP.md")
}

New-Item -ItemType Directory -Path (Join-Path $BASE_DIR "logs") -Force | Out-Null

Start-Service -name "llama-server" -logName "log-llama" `
    -exe "$LLAMA_DIR\build\bin\llama-server.exe" `
    -cwd $BASE_DIR `
    -procArgs @(
        "--models-preset", "preset-rtx-64gb\preset.ini",
        "--log-prompts-dir", ".\logs",
        "--fit", "off",
        "--host", $BIND_HOST,
        "--port", "9932",
        "-lv", "4",
        "--models-max", "1",
        "--cors-origins", "*",
        "--agent",
        "--allow-unauthenticated-tools",
        "--metrics",
        "--slots"
    )

Start-Service -name "ggmcp" -logName "log-ggmcp" `
    -exe "$GGMCP_DIR\build\ggmcp.exe" `
    -cwd $scratch `
    -procArgs @(
        "--host", $BIND_HOST,
        "--port", "9933",
        "--alias", "rtx-spark",
        "--instructions", '"Tools for the RTX Spark machine (rtx-spark, Windows on ARM). See README-MCP.md for more info."'
    )

Start-Service -name "manager" -logName "log-kiss" `
    -exe "$KISS_MGR_DIR\build\manager.exe" `
    -cwd $BASE_DIR `
    -procArgs @(
        "--host", $BIND_HOST,
        "--port", "9934",
        "--file", "servers.tsv"
    )

Write-Host "[+] Done"