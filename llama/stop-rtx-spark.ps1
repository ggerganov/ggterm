# rtx-spark fleet stop - the Windows on ARM twin of stop-rtx.sh
# usage: powershell -NoProfile -ExecutionPolicy Bypass -File stop-rtx-spark.ps1

$ErrorActionPreference = "Continue"

$BASE_DIR = Split-Path -Parent $MyInvocation.MyCommand.Path

function Stop-Service {
    param([string]$name, [string]$exe)

    $pidFile = Join-Path $BASE_DIR "$name.pid"
    $pids = @()

    if (Test-Path $pidFile) {
        $pids += @(Get-Content $pidFile) | ForEach-Object { "$_".Trim() }
        Remove-Item $pidFile
    }

    # the pid file alone is not enough: router mode spawns a child llama-server
    # per loaded model, so catch them by their executable path like pgrep does
    if (Test-Path $exe) {
        $img = [IO.Path]::GetFileName($exe)
        $pids += @(Get-CimInstance Win32_Process -Filter "Name='$img'" |
            Where-Object { $_.ExecutablePath -ieq $exe } |
            ForEach-Object ProcessId)
    }

    $pids = @($pids | Where-Object { $_ } | Sort-Object -Unique)

    if ($pids.Count -eq 0) {
        Write-Host "[+] No running $name found"
        return
    }

    Write-Host "[+] Stopping old ${name}: $($pids -join ' ')"
    foreach ($procId in $pids) {
        Stop-Process -Id $procId -ErrorAction SilentlyContinue
    }

    $left = $pids
    for ($i = 0; $i -lt 20; $i++) {
        $left = @($left | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
        if ($left.Count -eq 0) { break }
        Start-Sleep -Milliseconds 500
    }

    if ($left.Count -gt 0) {
        Write-Host "[+] Force killing ${name}: $($left -join ' ')"
        foreach ($procId in $left) {
            Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
        }
    } else {
        Write-Host "[+] Stopped $name"
    }
}

Stop-Service "llama-server" "$BASE_DIR\llama.cpp\build\bin\llama-server.exe"
Stop-Service "ggmcp"        "$BASE_DIR\ggmcp\build\ggmcp.exe"
Stop-Service "rpc-server"   "$BASE_DIR\llama.cpp\build\bin\ggml-rpc-server.exe"
Stop-Service "manager"      "$BASE_DIR\kiss-manager\build\manager.exe"
Stop-Service "kiss-server"  "$BASE_DIR\kiss-manager\build\server.exe"

Write-Host "[+] Done"