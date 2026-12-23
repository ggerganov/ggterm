# rtx-spark fleet start - Windows services managed by WinSW
# usage: powershell -NoProfile -ExecutionPolicy Bypass -File start-rtx-spark.ps1
#        Run from an elevated PowerShell session to register the services.
# each service logs to <logName>.txt and <logName>.txt.err in BASE_DIR and
# leaves a best-effort pid in <name>.pid

$ErrorActionPreference = "Stop"

$BASE_DIR   = Split-Path -Parent $MyInvocation.MyCommand.Path
$BIND_HOST  = "100.114.217.33"

$LLAMA_DIR    = Join-Path $BASE_DIR "llama.cpp"
$GGMCP_DIR    = Join-Path $BASE_DIR "ggmcp"
$WIN_SW       = Join-Path $BASE_DIR "tools\winsw\WinSW.exe"
$serviceIds   = @{
    'llama-server' = 'RtxSparkLlamaServer'
    'ggmcp'        = 'RtxSparkGgmcp'
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "Run start-rtx-spark.ps1 from an elevated PowerShell session to register Windows services."
}

function ConvertTo-RtxArgument {
    param([string]$Value)

    if ($Value.Length -eq 0) { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }

    $builder = New-Object System.Text.StringBuilder
    $builder.Append('"') | Out-Null
    $backslashes = 0
    foreach ($char in $Value.ToCharArray()) {
        if ($char -eq '\') {
            $backslashes++
        } elseif ($char -eq '"') {
            $builder.Append('\', $backslashes * 2 + 1) | Out-Null
            $builder.Append('"') | Out-Null
            $backslashes = 0
        } else {
            $builder.Append('\', $backslashes) | Out-Null
            $builder.Append($char) | Out-Null
            $backslashes = 0
        }
    }
    $builder.Append('\', $backslashes * 2) | Out-Null
    $builder.Append('"') | Out-Null
    return $builder.ToString()
}

function Write-RtxPidFile {
    param([string]$name, [string]$exe)

    $pidFile = Join-Path $BASE_DIR "$name.pid"
    $img = [IO.Path]::GetFileName($exe)
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue

    for ($i = 0; $i -lt 20; $i++) {
        $pids = @(Get-CimInstance Win32_Process -Filter "Name='$img'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -ieq $exe } |
            ForEach-Object ProcessId)
        if ($pids.Count -gt 0) {
            Set-Content -Path $pidFile -Value $pids
            return
        }
        Start-Sleep -Milliseconds 500
    }
}

function Wait-RtxService {
    param([string]$serviceId, [string]$logName)

    for ($i = 0; $i -lt 20; $i++) {
        $service = Get-Service -Name $serviceId -ErrorAction SilentlyContinue
        if ($service -and $service.Status -eq 'Running') { return }
        if ($service -and $service.Status -in @('Stopped', 'StopPending')) { break }
        Start-Sleep -Milliseconds 500
    }

    $service = Get-Service -Name $serviceId -ErrorAction SilentlyContinue
    $status = if ($service) { $service.Status } else { 'NotFound' }
    throw "Service $serviceId did not start (status: $status). Check $BASE_DIR\$logName.txt and $BASE_DIR\$logName.txt.err"
}

function Start-RtxService {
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
    if (-not (Test-Path $WIN_SW)) {
        throw "WinSW not found. Run .\setup-rtx-spark.ps1 first"
    }

    $serviceId = $serviceIds[$name]
    if (-not $serviceId) { throw "Unknown rtx-spark service $name" }
    $serviceDir = Join-Path $BASE_DIR "services\$name"
    New-Item -ItemType Directory -Path $serviceDir -Force | Out-Null
    $wrapperExe = Join-Path $serviceDir "$logName.exe"
    $configPath = Join-Path $serviceDir "$logName.xml"
    Copy-Item $WIN_SW $wrapperExe -Force

    $arguments = @($procArgs | ForEach-Object { ConvertTo-RtxArgument $_ }) -join ' '
    [xml]$config = @'
<service>
  <id />
  <name />
  <description />
  <executable />
  <arguments />
  <workingdirectory />
  <env name="HOME" value="" />
  <env name="USERPROFILE" value="" />
  <startmode>Automatic</startmode>
  <logpath />
  <log mode="roll-by-size">
    <sizeThreshold>1048576</sizeThreshold>
    <keepFiles>8</keepFiles>
  </log>
  <outfilepattern>.txt</outfilepattern>
  <errfilepattern>.txt.err</errfilepattern>
  <onfailure action="restart" delay="5 sec" />
  <stoptimeout>15 sec</stoptimeout>
</service>
'@
    $config.service.SelectSingleNode('id').InnerText = $serviceId
    $config.service.SelectSingleNode('name').InnerText = "RTX Spark $name"
    $config.service.SelectSingleNode('description').InnerText = "RTX Spark $name fleet service"
    $config.service.SelectSingleNode('executable').InnerText = $exe
    $config.service.SelectSingleNode('arguments').InnerText = $arguments
    $config.service.SelectSingleNode('workingdirectory').InnerText = $cwd
    $config.service.SelectSingleNode('logpath').InnerText = $BASE_DIR
    $config.service.SelectSingleNode("env[@name='HOME']").SetAttribute("value", $HOME)
    $config.service.SelectSingleNode("env[@name='USERPROFILE']").SetAttribute("value", $HOME)
    $config.Save($configPath)

    $existing = Get-CimInstance Win32_Service -Filter "Name='$serviceId'" -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.PathName -notlike "*$wrapperExe*") {
            throw "Service $serviceId already exists and is not managed by this script"
        }
        & $wrapperExe uninstall
        if ($LASTEXITCODE -ne 0) { throw "Failed to uninstall $serviceId" }
    }

    & $wrapperExe install
    if ($LASTEXITCODE -ne 0) { throw "Failed to install $serviceId" }

    Write-Host "[+] Starting $name -> $BASE_DIR\$logName.txt"
    Microsoft.PowerShell.Management\Start-Service -Name $serviceId -ErrorAction Stop
    Wait-RtxService -serviceId $serviceId -logName $logName
    Write-RtxPidFile -name $name -exe $exe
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

Start-RtxService -name "llama-server" -logName "log-llama" `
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

Start-RtxService -name "ggmcp" -logName "log-ggmcp" `
    -exe "$GGMCP_DIR\build\ggmcp.exe" `
    -cwd $scratch `
    -procArgs @(
        "--host", $BIND_HOST,
        "--port", "9933",
        "--alias", "rtx-spark",
        "--instructions", "Tools for the RTX Spark machine (rtx-spark, Windows on ARM). See README-MCP.md for more info."
    )

Write-Host "[+] Done"
