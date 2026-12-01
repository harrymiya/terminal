param(
    [switch]$NoRestore,
    [switch]$SkipPackage,
    [switch]$NoSdkBootstrap,
    [string]$DotnetChannel = '10.0'
)

$ErrorActionPreference = 'Stop'
$nativeRoot = Join-Path $PSScriptRoot 'native'
$webRoot = Join-Path $nativeRoot 'web'
$sdkInstallDir = Join-Path $env:LOCALAPPDATA 'RemoteDevTerminal-dotnet-sdk'
$sdkInstallHint = 'winget install Microsoft.DotNet.SDK.10'

function Get-DotnetWithSdk {
    $candidates = @(
        (Get-Command dotnet -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        (Join-Path $sdkInstallDir 'dotnet.exe')
        (Join-Path $env:ProgramFiles 'dotnet\dotnet.exe')
    )
    foreach ($candidate in $candidates) {
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        if (-not (Test-Path -LiteralPath $candidate)) { continue }
        $sdks = & $candidate --list-sdks 2>$null
        if ($LASTEXITCODE -eq 0 -and $sdks) {
            return @{ Path = $candidate; Sdks = @($sdks) }
        }
    }
    return $null
}

function Install-LocalDotnetSdk {
    param([string]$Channel)

    $installer = Join-Path ([IO.Path]::GetTempPath()) ('dotnet-install-{0}.ps1' -f [Guid]::NewGuid().ToString('N'))
    Write-Host "No .NET SDK found. Installing .NET SDK $Channel into $sdkInstallDir (no admin rights needed)..."
    try {
        Invoke-WebRequest -Uri 'https://dot.net/v1/dotnet-install.ps1' -OutFile $installer -UseBasicParsing
        & $installer -Channel $Channel -InstallDir $sdkInstallDir -NoPath
    } catch {
        throw "Failed to install the .NET SDK automatically: $($_.Exception.Message)`nInstall it manually and retry: $sdkInstallHint"
    } finally {
        Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue
    }

    $dotnetPath = Join-Path $sdkInstallDir 'dotnet.exe'
    if (-not (Test-Path -LiteralPath $dotnetPath)) {
        throw "The .NET SDK installer did not create $dotnetPath. Install it manually and retry: $sdkInstallHint"
    }
    $installedSdks = & $dotnetPath --list-sdks 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $installedSdks) {
        throw "The .NET SDK installed into $sdkInstallDir is not usable. Install it manually and retry: $sdkInstallHint"
    }
    return $dotnetPath
}

if (-not (Get-Command npm -CommandType Application -ErrorAction SilentlyContinue)) {
    throw 'Node.js and npm are required to build the bundled terminal UI.'
}

$dotnetInfo = Get-DotnetWithSdk
if (-not $dotnetInfo) {
    if ($NoSdkBootstrap) {
        throw "No .NET SDK found. Install it with: $sdkInstallHint"
    }
    $dotnetPath = Install-LocalDotnetSdk -Channel $DotnetChannel
    $env:DOTNET_ROOT = $sdkInstallDir
    $env:PATH = "$sdkInstallDir;$env:PATH"
    $dotnetInfo = @{ Path = $dotnetPath; Sdks = @(& $dotnetPath --list-sdks) }
}

$dotnet = $dotnetInfo.Path
$sdkVersion = ($dotnetInfo.Sdks | Select-Object -First 1) -replace '\s*\[.*$', ''
Write-Host "Using .NET SDK $sdkVersion ($dotnet)"
$env:DOTNET_NOLOGO = '1'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'

Push-Location $webRoot
try {
    if (Test-Path -LiteralPath (Join-Path $webRoot 'package-lock.json')) {
        npm ci --no-audit --no-fund
    } else {
        npm install --no-audit --no-fund
    }
    if ($LASTEXITCODE -ne 0) { throw "npm install failed with exit code $LASTEXITCODE" }
    npm run build
    if ($LASTEXITCODE -ne 0) { throw "npm build failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}

$publishDir = Join-Path $nativeRoot 'publish'
if (-not $NoRestore) {
    & $dotnet publish (Join-Path $nativeRoot 'RemoteDevTerminal.csproj') -c Release -o $publishDir
} else {
    & $dotnet publish (Join-Path $nativeRoot 'RemoteDevTerminal.csproj') -c Release --no-restore -o $publishDir
}
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed with exit code $LASTEXITCODE" }

$sshSource = Join-Path $nativeRoot 'vendor\openssh'
$sshTarget = Join-Path $publishDir 'OpenSSH'
if (-not (Test-Path -LiteralPath (Join-Path $sshSource 'ssh.exe'))) {
    throw 'Bundled OpenSSH client is missing from windows\native\vendor\openssh.'
}
New-Item -ItemType Directory -Force -Path $sshTarget | Out-Null
Copy-Item -Path (Join-Path $sshSource '*') -Destination $sshTarget -Recurse -Force

$www = Join-Path $publishDir 'www'
New-Item -ItemType Directory -Force -Path $www | Out-Null
Copy-Item (Join-Path $nativeRoot 'www\*') $www -Recurse -Force
Write-Host "Build complete: $publishDir"

if ($SkipPackage) { return }

$distDir = Join-Path $PSScriptRoot 'dist'
$packageRoot = Join-Path $distDir 'RemoteDevTerminal-win-x64'
New-Item -ItemType Directory -Force -Path $distDir | Out-Null
$distPrefix = [IO.Path]::GetFullPath($distDir).TrimEnd('\') + '\'
$packagePath = [IO.Path]::GetFullPath($packageRoot)
if (-not $packagePath.StartsWith($distPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Package output path escaped the windows\dist folder.'
}
if (Test-Path -LiteralPath $packageRoot) { Remove-Item -LiteralPath $packageRoot -Recurse -Force }
$packagePublish = Join-Path $packageRoot 'native\publish'
New-Item -ItemType Directory -Force -Path $packagePublish | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'install.bat') $packageRoot -Force
Copy-Item (Join-Path $PSScriptRoot 'install.ps1') $packageRoot -Force
Copy-Item (Join-Path $PSScriptRoot 'README.md') $packageRoot -Force
Get-ChildItem -LiteralPath $publishDir -Force | ForEach-Object {
    if ($_.PSIsContainer) {
        Copy-Item -LiteralPath $_.FullName -Destination $packagePublish -Recurse -Force
    } elseif ($_.Extension -notin @('.pdb', '.xml')) {
        Copy-Item -LiteralPath $_.FullName -Destination $packagePublish -Force
    }
}
$archive = Join-Path $distDir 'RemoteDevTerminal-win-x64.zip'
Compress-Archive -Path (Join-Path $packageRoot '*') -DestinationPath $archive -Force
Write-Host "Install package: $archive"
