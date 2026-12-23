# rtx-spark fleet setup - the Windows on ARM twin of setup-rtx.sh, with the
# helpers of common.sh inlined for PowerShell: rtx-spark has no bash fleet
# (its git-bash lacks pgrep/setsid), so the machine keeps .ps1 scripts
# usage: powershell -NoProfile -ExecutionPolicy Bypass -File setup-rtx-spark.ps1
#        [-Llama <ref>] [-Ggmcp <ref>]
# a ref is a branch, a tag or a commit hash; the defaults are the machine's

param(
    [string]$Llama = "master",
    [string]$Ggmcp = "gg/deepseek-v4.1-flash-1214-1"
)

$ErrorActionPreference = "Stop"

$BASE_DIR = Split-Path -Parent $MyInvocation.MyCommand.Path

function Install-RtxWinSw {
    $dir = Join-Path $BASE_DIR "tools\winsw"
    $exe = Join-Path $dir "WinSW.exe"
    if (Test-Path $exe) { return }

    $osArch = (Get-CimInstance Win32_OperatingSystem).OSArchitecture
    $asset = if ($osArch -match 'ARM.*64') {
        'WinSW-arm64.exe'
    } elseif ($osArch -match '64') {
        'WinSW-x64.exe'
    } else {
        'WinSW-x86.exe'
    }
    $url = "https://github.com/winsw/winsw/releases/download/v2.15.0/$asset"
    $temp = Join-Path $env:TEMP $asset

    Write-Host "[+] Installing WinSW ($asset)"
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $temp -TimeoutSec 120
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item $temp $exe -Force
    Remove-Item $temp -Force -ErrorAction SilentlyContinue
}

function Test-IsCommit([string]$ref) {
    return $ref -match '^[0-9a-fA-F]{7,40}$'
}

# clone or move one repo to its ref; a hash is pinned in a detached HEAD,
# a branch is kept on top of its remote tip, a tag stays where it is
function Update-Repo([string]$dir, [string]$url, [string]$ref) {
    $name = Split-Path -Leaf $dir

    if (Test-Path (Join-Path $dir ".git")) {
        Write-Host "[+] Updating $dir ($ref)"

        if (Test-IsCommit $ref) {
            # fetch a commit by hash when the server allows it, a full fetch is the fallback
            cmd /c "git -C `"$dir`" fetch --quiet --tags origin $ref 2>nul"
            if ($LASTEXITCODE -ne 0) {
                git -C $dir fetch --quiet --tags --prune origin
            }
        } else {
            git -C $dir fetch --quiet --tags --prune origin
        }
    } else {
        Write-Host "[+] Cloning $url ($ref) into $dir"

        if (Test-IsCommit $ref) {
            git clone --quiet $url $dir
        } else {
            git clone --quiet --branch $ref $url $dir
        }
    }

    if (Test-IsCommit $ref) {
        git -C $dir checkout --quiet --detach $ref
        if ($LASTEXITCODE -ne 0) {
            Write-Host "[!] ${name}: commit $ref not found in $dir"
            exit 1
        }
    } else {
        git -C $dir checkout --quiet $ref
        if ($LASTEXITCODE -ne 0) {
            Write-Host "[!] ${name}: ref $ref not found in $dir"
            exit 1
        }
    }

    # a branch is kept on top of its remote tip, a tag stays where it is
    git -C $dir rev-parse --quiet --verify "refs/remotes/origin/$ref" | Out-Null
    if ($LASTEXITCODE -eq 0) {
        git -C $dir reset --quiet --hard "origin/$ref"
    }

    Write-Host ("    - HEAD: " + (git -C $dir log -1 --format="%h %s"))

    if (Get-Command git-lfs -ErrorAction SilentlyContinue) {
        git -C $dir lfs pull
    }
}

# build one repo with the machine's toolchain: MSVC arm64 from the VS Build
# Tools and their bundled cmake/ninja, the same way C:\development\build_*.bat do
function Build-Repo([string]$dir, [string[]]$cmakeArgs) {
    Write-Host "[+] Building $(Split-Path -Leaf $dir)"

    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $vswhere)) { throw "vswhere not found: $vswhere" }

    $vs = & $vswhere -latest -products * -property installationPath
    if (-not $vs) { throw "no Visual Studio installation found by vswhere" }

    $vcvars   = Join-Path $vs "VC\Auxiliary\Build\vcvarsarm64.bat"
    $cmakeBin = Join-Path $vs "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin"
    $ninjaBin = Join-Path $vs "Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja"
    if (-not (Test-Path $vcvars)) { throw "vcvars not found: $vcvars" }

    # a temporary .bat, the way C:\development\build_*.bat do it: inside one
    # cmd /c line with &&, %PATH% expands before vcvars runs and loses its tools;
    # a batch file expands each line when it executes instead
    $bat = Join-Path $env:TEMP ("ggterm-build-" + [guid]::NewGuid().ToString("N") + ".bat")
    @(
        ('call "' + $vcvars + '" || exit /b 1'),
        ('set "PATH=' + $cmakeBin + ';' + $ninjaBin + ';%PATH%"'),
        ('cmake -S "' + $dir + '" -B "' + $dir + '\build" ' + ($cmakeArgs -join " ")),
        ('if errorlevel 1 exit /b 1'),
        ('cmake --build "' + $dir + '\build" -j'),
        ('if errorlevel 1 exit /b 1')
    ) | Set-Content -Path $bat -Encoding ASCII

    cmd /c "`"$bat`""
    $code = $LASTEXITCODE
    Remove-Item $bat
    if ($code -ne 0) { throw "build failed: $dir" }
}

Update-Repo "$BASE_DIR\llama.cpp" "https://github.com/ggml-org/llama.cpp" $Llama
Build-Repo "$BASE_DIR\llama.cpp" @("-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release", "-DLLAMA_BUILD_TESTS=OFF", "-DGGML_CUDA=ON")

Update-Repo "$BASE_DIR\ggmcp" "https://github.com/ggerganov/ggmcp" $Ggmcp
Build-Repo "$BASE_DIR\ggmcp" @("-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release", "-DGGMCP_BUILD_TESTS=OFF")

Install-RtxWinSw
Write-Host "[+] Done"
