param(
    [string]$VcpkgExe = "",
    [string]$AndroidSdkRoot = "",
    [string[]]$Abis = @("arm64-v8a", "x86_64"),
    [switch]$SkipDependencies
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path

function Resolve-SdkRoot {
    if ($AndroidSdkRoot) {
        return (Resolve-Path $AndroidSdkRoot).Path
    }
    if ($env:ANDROID_SDK_ROOT) {
        return (Resolve-Path $env:ANDROID_SDK_ROOT).Path
    }
    if ($env:ANDROID_HOME) {
        return (Resolve-Path $env:ANDROID_HOME).Path
    }
    return (Join-Path $repoRoot ".tools\android-sdk")
}

function Install-SdkPackages([string]$sdkRoot) {
    $sdkManager = Join-Path $sdkRoot "cmdline-tools\latest\bin\sdkmanager.bat"
    if (-not (Test-Path $sdkManager)) {
        $toolsZip = Join-Path $repoRoot ".tools\commandlinetools-win.zip"
        $unpack = Join-Path $repoRoot ".tools\cmdline-tools-unpack"
        New-Item -ItemType Directory -Force -Path (Split-Path $toolsZip) | Out-Null
        if (-not (Test-Path $toolsZip)) {
            Invoke-WebRequest -UseBasicParsing `
                -Uri "https://dl.google.com/android/repository/commandlinetools-win-11076708_latest.zip" `
                -OutFile $toolsZip
        }
        if (-not (Test-Path $unpack)) {
            Expand-Archive -LiteralPath $toolsZip -DestinationPath $unpack
        }
        $latest = Join-Path $sdkRoot "cmdline-tools\latest"
        New-Item -ItemType Directory -Force -Path $latest | Out-Null
        Copy-Item -Path (Join-Path $unpack "cmdline-tools\*") -Destination $latest -Recurse -Force
    }
    $answers = (("y" + [Environment]::NewLine) * 40)
    $answers | & $sdkManager "--sdk_root=$sdkRoot" --licenses | Out-Null
    & $sdkManager "--sdk_root=$sdkRoot" `
        "platform-tools" `
        "platforms;android-35" `
        "build-tools;35.0.0" `
        "ndk;27.0.12077973" `
        "cmake;3.22.1"
}

function Install-OpenVpn3Source {
    $destination = Join-Path $repoRoot "third_party\openvpn3"
    if (Test-Path (Join-Path $destination "client\ovpncli.cpp")) {
        return $destination
    }
    $lock = Get-Content (Join-Path $repoRoot "third_party\openvpn3.lock") -Raw |
        ConvertFrom-Json
    $zip = Join-Path $repoRoot ".tools\openvpn3-$($lock.commit).zip"
    $unpack = Join-Path $repoRoot ".tools\openvpn3-unpack"
    if (-not (Test-Path $zip)) {
        Invoke-WebRequest -UseBasicParsing `
            -Uri "https://codeload.github.com/OpenVPN/openvpn3/zip/$($lock.commit)" `
            -OutFile $zip
    }
    if (-not (Test-Path $unpack)) {
        Expand-Archive -LiteralPath $zip -DestinationPath $unpack
    }
    $source = Get-ChildItem $unpack -Directory | Select-Object -First 1
    New-Item -ItemType Directory -Force -Path $destination | Out-Null
    Copy-Item -Path (Join-Path $source.FullName "*") -Destination $destination -Recurse -Force
    return $destination
}

function Resolve-VcpkgExe {
    $candidates = @(
        $VcpkgExe,
        $env:VCPKG_EXE,
        $(if ($env:VCPKG_ROOT) { Join-Path $env:VCPKG_ROOT "vcpkg.exe" }),
        (Join-Path $repoRoot ".tools\vcpkg\vcpkg.exe"),
        (Join-Path $repoRoot ".worktrees\windows-multi-session\build\vcpkg\vcpkg.exe")
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path $candidate)) {
            return (Resolve-Path $candidate).Path
        }
    }
    throw "vcpkg.exe not found. Set VCPKG_EXE to an existing vcpkg executable."
}

$sdkRoot = Resolve-SdkRoot
Install-SdkPackages $sdkRoot
$openVpn3Root = Install-OpenVpn3Source
$ndkRoot = Join-Path $sdkRoot "ndk\27.0.12077973"
$env:ANDROID_SDK_ROOT = $sdkRoot
$env:ANDROID_HOME = $sdkRoot
$env:ANDROID_NDK_HOME = $ndkRoot
$env:ANDROID_NDK_ROOT = $ndkRoot

$sdkValue = $sdkRoot -replace "\\", "/"
"sdk.dir=$sdkValue" | Set-Content -Encoding ASCII `
    (Join-Path $repoRoot "android\local.properties")

if (-not $SkipDependencies) {
    $vcpkg = Resolve-VcpkgExe
    if (-not (Get-Command perl -ErrorAction SilentlyContinue)) {
        $msysPerl = "C:\msys64\usr\bin"
        if (Test-Path (Join-Path $msysPerl "perl.exe")) {
            $env:PATH = "$msysPerl;$env:PATH"
        } else {
            throw "Perl is required to build OpenSSL for Android."
        }
    }
    $depsRoot = Join-Path $repoRoot ".tools\vcpkg-android"
    $overlayPorts = Join-Path $openVpn3Root "deps\vcpkg-ports"
    foreach ($abi in $Abis) {
        if ($abi -eq "arm64-v8a") {
            $triplet = "arm64-android"
        } elseif ($abi -eq "x86_64") {
            $triplet = "x64-android"
        } else {
            throw "Unsupported ABI: $abi"
        }
        & $vcpkg install asio fmt jsoncpp lz4 openssl xxhash `
            "--triplet=$triplet" `
            "--overlay-ports=$overlayPorts" `
            "--x-install-root=$depsRoot" `
            --clean-after-build
        if ($LASTEXITCODE -ne 0) {
            throw "vcpkg failed for $triplet"
        }
    }
}

Write-Output "Android SDK: $sdkRoot"
Write-Output "OpenVPN3:   $openVpn3Root"
Write-Output "Next: cd android; .\gradlew.bat assembleDebug"
