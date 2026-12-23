# rtx-spark fleet stop - Windows services managed by WinSW
# usage: powershell -NoProfile -ExecutionPolicy Bypass -File stop-rtx-spark.ps1

$ErrorActionPreference = "Continue"

$BASE_DIR = Split-Path -Parent $MyInvocation.MyCommand.Path
$serviceIds = @{
    'llama-server' = 'RtxSparkLlamaServer'
    'ggmcp'        = 'RtxSparkGgmcp'
    'manager'      = 'RtxSparkManager'
}

function Stop-RtxWindowsServices {
    $names = @('llama-server', 'ggmcp', 'manager') | ForEach-Object {
        $serviceIds[$_]
    }

    foreach ($serviceName in $names) {
        if (Get-Service -Name $serviceName -ErrorAction SilentlyContinue) {
            Write-Host "[+] Stopping service $serviceName"
            Microsoft.PowerShell.Management\Stop-Service -Name $serviceName -ErrorAction SilentlyContinue
        }
    }

    for ($i = 0; $i -lt 30; $i++) {
        $remaining = @($names | ForEach-Object {
            Get-Service -Name $_ -ErrorAction SilentlyContinue
        } | Where-Object { $_ -and $_.Status -ne 'Stopped' })
        if ($remaining.Count -eq 0) { break }
        Start-Sleep -Seconds 1
    }

    foreach ($serviceName in $names) {
        $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
        if ($service -and $service.Status -ne 'Stopped') {
            Microsoft.PowerShell.Management\Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Seconds 1
}

function Remove-LegacyRtxManager {
    $serviceName = 'RtxSparkManager'
    $service = Get-CimInstance Win32_Service -Filter "Name='$serviceName'" -ErrorAction SilentlyContinue
    if (-not $service) { return }

    $wrapper = Join-Path $BASE_DIR 'services\manager\log-kiss.exe'
    if ($service.PathName -notlike "*$wrapper*") {
        Write-Host "[!] $serviceName is not managed by this script; leaving it unchanged"
        return
    }

    $current = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    if ($current -and $current.Status -ne 'Stopped') {
        Write-Host "[!] $serviceName is still running; leaving it registered"
        return
    }

    Write-Host "[+] Removing legacy service $serviceName"
    sc.exe delete $serviceName | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[!] Failed to remove legacy service $serviceName"
    }
}

function Stop-RtxProcesses {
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

Stop-RtxWindowsServices
Remove-LegacyRtxManager

Stop-RtxProcesses "llama-server" "$BASE_DIR\llama.cpp\build\bin\llama-server.exe"
Stop-RtxProcesses "ggmcp"        "$BASE_DIR\ggmcp\build\ggmcp.exe"
Stop-RtxProcesses "rpc-server"   "$BASE_DIR\llama.cpp\build\bin\ggml-rpc-server.exe"
Stop-RtxProcesses "manager"      "$BASE_DIR\kiss-manager\build\manager.exe"
Stop-RtxProcesses "kiss-server"  "$BASE_DIR\kiss-manager\build\server.exe"

Write-Host "[+] Done"
