[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?$')][string]$Version,
    [Parameter(Mandatory)][string]$JarPath,
    [string]$OutputDirectory = 'dist',
    [string]$ToolDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'CardBattle-Windows-tools'),
    [string]$BuildDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'CardBattle-Windows-build'),
    [switch]$KeepWork
)

$ErrorActionPreference = 'Stop'
if (!$IsWindows -or [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Build the Windows x64 ZIP on Windows x64 with PowerShell 7 or later.'
}
$jdkRelease = 'jdk-25.0.5.1+2'
$jdkBase = 'https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2'
$jdkFile = 'OpenJDK25U-jdk_x64_windows_hotspot_25.0.5.1_2.zip'
$jdkSource = "$jdkBase/OpenJDK25U-jdk-sources_25.0.5.1_2.tar.gz"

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
$java = Join-Path $jdk 'bin/java.exe'
$jpackage = Join-Path $jdk 'bin/jpackage.exe'
$appName = 'CardBattle'
$versionNumber = ($Version -split '-', 2)[0]
$baseName = "CardBattle-$Version-Windows-x64"
$archive = Join-Path $output "$baseName.zip"
if (Test-Path -LiteralPath $archive) { throw "The ZIP already exists: $archive" }

$work = Join-Path $BuildDirectory ('build-' + [guid]::NewGuid().ToString('N'))
$inputDir = Join-Path $work 'input'
$runtime = Join-Path $work 'runtime'
$images = Join-Path $work 'images'
New-Item -Path $inputDir, $images -ItemType Directory | Out-Null
$stagedJar = Join-Path $inputDir "CardBattle-$Version.jar"
Copy-Item -LiteralPath $jar -Destination $stagedJar
Set-Content -LiteralPath (Join-Path $inputDir 'Temurin-Source.txt') -Value @(
    "Runtime: Eclipse Temurin $jdkRelease (Windows x64)",
    'License: GNU General Public License version 2 with the Classpath Exception.',
    'Runtime notices and licenses are in the runtime/legal directory.',
    "Corresponding source: $jdkSource"
) -Encoding utf8NoBOM

$jarVersion = Invoke-Tool $java @('-jar', $stagedJar, '--version')
if ($jarVersion -cne "CardBattle $Version") { throw "The release JAR reports '$jarVersion'." }

Invoke-Tool (Join-Path $jdk 'bin/jlink.exe') @('--add-modules',
    'java.desktop,java.net.http,jdk.httpserver,jdk.crypto.ec,jdk.localedata',
    '--no-header-files', '--no-man-pages', '--strip-debug', '--compress=zip-6', '--output', $runtime)
Invoke-Tool $jpackage @('--type', 'app-image', '--temp', (Join-Path $work 'app-temp'),
    '--name', $appName, '--app-version', $versionNumber,
    '--vendor', 'CardBattle', '--input', $inputDir, '--main-jar', (Split-Path $stagedJar -Leaf),
    '--runtime-image', $runtime, '--dest', $images)
$versionedImage = Join-Path $images $baseName
Rename-Item -LiteralPath (Join-Path $images $appName) -NewName $baseName
$packed = Join-Path $work "$baseName.zip"
[System.IO.Compression.ZipFile]::CreateFromDirectory($versionedImage, $packed, 'Optimal', $true)
$extracted = Join-Path $work 'extracted'
[System.IO.Compression.ZipFile]::ExtractToDirectory($packed, $extracted)
$image = Join-Path $extracted $baseName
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

Move-Item -LiteralPath $packed -Destination $archive
$checksum = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath "$archive.sha256" -Value "$checksum  $(Split-Path $archive -Leaf)" -Encoding ascii
Set-Content -LiteralPath (Join-Path $output "CardBattle-$Version-Temurin-source.txt") -Value $jdkSource -Encoding ascii
Write-Output "Portable ZIP: $archive"
Write-Output "SHA-256: $checksum"
if (!$KeepWork) {
    $resolvedWork = (Resolve-Path -LiteralPath $work).Path
    if ((Split-Path -Parent $resolvedWork) -ne $BuildDirectory) { throw 'Unexpected ZIP build directory.' }
    Remove-Item -LiteralPath $resolvedWork -Recurse -Force
}
