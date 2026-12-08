[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?$')][string]$Version,
    [Parameter(Mandatory)][string]$JarPath,
    [Parameter(Mandatory)][ValidateSet('Stable', 'Preview')][string]$Channel,
    [string]$OutputDirectory = 'dist',
    [string]$ToolDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'CardBattle-Windows-tools'),
    [string]$BuildDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'CardBattle-Windows-build'),
    [switch]$KeepWork
)

$ErrorActionPreference = 'Stop'
if (!$IsWindows -or [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Build the Windows x64 installer on Windows x64 with PowerShell 7 or later.'
}
$jdkRelease = 'jdk-25.0.5.1+2'
$jdkBase = 'https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2'
$jdkFile = 'OpenJDK25U-jdk_x64_windows_hotspot_25.0.5.1_2.zip'
$jdkSource = "$jdkBase/OpenJDK25U-jdk-sources_25.0.5.1_2.tar.gz"
$wixVersion = 'wix3141rtm'
$wixFile = 'wix314-binaries.zip'
$wixUri = "https://github.com/wixtoolset/wix3/releases/download/$wixVersion/$wixFile"

function Expand-VerifiedTool([string]$Name, [string]$Url, [string]$Sha256, [string]$Directory) {
    $archive = Join-Path $ToolDirectory $Name
    if (!(Test-Path -LiteralPath $archive -PathType Leaf)) {
        $temporary = "$archive.$([guid]::NewGuid().ToString('N')).partial"
        Invoke-WebRequest -Uri $Url -OutFile $temporary -TimeoutSec 240
        if ((Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash -ne $Sha256) {
            throw "Downloaded $Name has an unexpected SHA-256 checksum."
        }
        Move-Item -LiteralPath $temporary -Destination $archive
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $Sha256) {
        throw "Cached $Name has an unexpected SHA-256 checksum."
    }
    $destination = Join-Path $ToolDirectory $Directory
    $marker = Join-Path $destination '.verified-extract'
    if (!(Test-Path -LiteralPath $marker -PathType Leaf)) {
        Expand-Archive -LiteralPath $archive -DestinationPath $destination -Force
        Set-Content -LiteralPath $marker -Value $Sha256 -Encoding ascii
    }
    $destination
}

function Invoke-Tool([string]$FilePath, [string[]]$Arguments) {
    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$(Split-Path $FilePath -Leaf) exited with status $LASTEXITCODE."
    }
}

$jar = (Resolve-Path -LiteralPath $JarPath).Path
$output = (New-Item -Path $OutputDirectory -ItemType Directory -Force).FullName
$ToolDirectory = (New-Item -Path $ToolDirectory -ItemType Directory -Force).FullName
$BuildDirectory = (New-Item -Path $BuildDirectory -ItemType Directory -Force).FullName
$jdkDirectory = Expand-VerifiedTool $jdkFile "$jdkBase/$jdkFile" `
    '849d380ab0a64d9098e7d3a2de28beb73841c3b255c8284f019ccd8748c5eb5b' 'temurin-25.0.5.1_2'
$jdk = (Get-ChildItem -LiteralPath $jdkDirectory -Directory | Where-Object Name -EQ $jdkRelease | Select-Object -First 1).FullName
$wix = Expand-VerifiedTool $wixFile $wixUri `
    '6ac824e1642d6f7277d0ed7ea09411a508f6116ba6fae0aa5f2c7daa2ff43d31' $wixVersion
$java = Join-Path $jdk 'bin/java.exe'
$jpackage = Join-Path $jdk 'bin/jpackage.exe'
$originalPath = $env:Path
$env:Path = "$wix;$originalPath"

$appName = if ($Channel -eq 'Stable') { 'CardBattle' } else { 'CardBattle Preview' }
$upgradeId = if ($Channel -eq 'Stable') { '4339cd72-619c-47f1-9de6-47f1166ab111' } else { '76ce58a9-4737-4339-b677-ad5b93c322b2' }
$versionNumber = ($Version -split '-', 2)[0]
$installer = Join-Path $output "CardBattle-$Version-Windows-x64.exe"
if (Test-Path -LiteralPath $installer) { throw "The installer already exists: $installer" }

$work = Join-Path $BuildDirectory ('build-' + [guid]::NewGuid().ToString('N'))
$inputDir = Join-Path $work 'input'
$runtime = Join-Path $work 'runtime'
$images = Join-Path $work 'images'
$packages = Join-Path $work 'packages'
New-Item -Path $inputDir, $images, $packages -ItemType Directory | Out-Null
$stagedJar = Join-Path $inputDir "CardBattle-$Version.jar"
Copy-Item -LiteralPath $jar -Destination $stagedJar
Set-Content -LiteralPath (Join-Path $inputDir 'Temurin-Source.txt') -Value @(
    "Runtime: Eclipse Temurin $jdkRelease (Windows x64)",
    'License: GNU General Public License version 2 with the Classpath Exception.',
    'Runtime notices and licenses are in the runtime/legal directory.',
    "Corresponding source: $jdkSource"
) -Encoding utf8NoBOM

try {
    $jarVersion = Invoke-Tool $java @('-jar', $stagedJar, '--version')
    if ($jarVersion -cne "CardBattle $Version") { throw "The release JAR reports '$jarVersion'." }

    Invoke-Tool (Join-Path $jdk 'bin/jlink.exe') @('--add-modules',
        'java.desktop,java.net.http,jdk.httpserver,jdk.crypto.ec,jdk.localedata',
        '--no-header-files', '--no-man-pages', '--strip-debug', '--compress=zip-6', '--output', $runtime)
    Invoke-Tool $jpackage @('--type', 'app-image', '--temp', (Join-Path $work 'app-temp'),
        '--name', $appName, '--app-version', $versionNumber,
        '--vendor', 'CardBattle', '--input', $inputDir, '--main-jar', (Split-Path $stagedJar -Leaf),
        '--runtime-image', $runtime, '--dest', $images)
    $image = Join-Path $images $appName
    $installedJar = Join-Path $image "app/CardBattle-$Version.jar"
    if ((Get-FileHash -LiteralPath $installedJar).Hash -ne (Get-FileHash -LiteralPath $jar).Hash) {
        throw 'The Windows app image contains a different JAR.'
    }
    if (!(Test-Path -LiteralPath (Join-Path $image 'runtime/legal/java.base/LICENSE') -PathType Leaf)) {
        throw 'The bundled runtime license is missing.'
    }

    $previousJavaHome = $env:JAVA_HOME
    $launcherPath = $env:Path
    try {
        $env:JAVA_HOME = $null
        $env:Path = ''
        $localJava = Join-Path $image 'runtime/bin/java.exe'
        if ((Invoke-Tool $localJava @('-jar', $installedJar, '--version')) -cne "CardBattle $Version") {
            throw 'The bundled Java runtime could not run the release JAR.'
        }
        $launcher = Start-Process -FilePath (Join-Path $image "$appName.exe") -ArgumentList '--version' `
            -WindowStyle Hidden -PassThru
        if (!$launcher.WaitForExit(30000)) {
            Stop-Process -InputObject $launcher -ErrorAction SilentlyContinue
            throw 'The native launcher did not exit after reporting its version.'
        }
        if ($launcher.ExitCode -ne 0) { throw "The native launcher exited with status $($launcher.ExitCode)." }
    } finally {
        $env:Path = $launcherPath
        $env:JAVA_HOME = $previousJavaHome
    }

    Invoke-Tool $jpackage @('--type', 'exe', '--temp', (Join-Path $work 'exe-temp'),
        '--name', $appName, '--app-version', $versionNumber,
        '--vendor', 'CardBattle', '--app-image', $image, '--dest', $packages,
        '--win-upgrade-uuid', $upgradeId, '--win-per-user-install', '--win-dir-chooser',
        '--win-menu', '--win-menu-group', 'CardBattle', '--win-shortcut')
    $package = @(Get-ChildItem -LiteralPath $packages -File -Filter '*.exe')
    if ($package.Count -ne 1 -or $package[0].Length -lt 1MB) { throw 'Expected one Windows EXE installer.' }
    Move-Item -LiteralPath $package[0].FullName -Destination $installer
    $checksum = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content -LiteralPath "$installer.sha256" -Value "$checksum  $(Split-Path $installer -Leaf)" -Encoding ascii
    Set-Content -LiteralPath (Join-Path $output "CardBattle-$Version-Temurin-source.txt") -Value $jdkSource -Encoding ascii
    Write-Output "Installer: $installer"
    Write-Output "SHA-256: $checksum"
    if (!$KeepWork) {
        $resolvedWork = (Resolve-Path -LiteralPath $work).Path
        if ((Split-Path -Parent $resolvedWork) -ne $BuildDirectory) { throw 'Unexpected installer build directory.' }
        Remove-Item -LiteralPath $resolvedWork -Recurse -Force
    }
} finally {
    $env:Path = $originalPath
}
