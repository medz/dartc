# Installs dartc on Windows from the releases on GitHub.
#
#   irm https://raw.githubusercontent.com/medz/dartc/main/install.ps1 | iex
#
# An argument names a release, such as v0.8.5, in place of the latest one:
#
#   iex "& {$(irm https://raw.githubusercontent.com/medz/dartc/main/install.ps1)} v0.8.5"
#
# DARTC_INSTALL is the directory to install in, ~\.dartc by default, and
# DARTC_NO_MODIFY_PATH=1 leaves the PATH of the user as it is.
param([string]$Release)

# A script that `iex` runs must not end the shell of the user with `exit`.
& {
  $ErrorActionPreference = 'Stop'
  # The progress bar makes downloads of Windows PowerShell many times slower.
  $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = 'Tls12'

  # A 32-bit or translated PowerShell sees another processor than the machine's.
  $machine = (Get-ItemProperty `
    'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
  ).PROCESSOR_ARCHITECTURE
  $processor = switch ($machine) {
    'AMD64' { 'x64' }
    'ARM64' { 'arm64' }
    default { throw "there is no dartc for $machine" }
  }
  $archive = "dartc-windows_$processor.tar.xz"
  $releases = 'https://github.com/medz/dartc/releases'
  $from = if ($Release) {
    "$releases/download/$Release"
  } else {
    "$releases/latest/download"
  }

  $temporary = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
  New-Item -ItemType Directory $temporary | Out-Null
  try {
    Write-Host "Downloading $from/$archive"
    Invoke-WebRequest -UseBasicParsing "$from/$archive" -OutFile "$temporary\$archive"
    Invoke-WebRequest -UseBasicParsing "$from/SHA256SUMS" -OutFile "$temporary\SHA256SUMS"
    $line = Get-Content "$temporary\SHA256SUMS" |
      Where-Object { $_.EndsWith(" $archive") }
    $actual = (Get-FileHash "$temporary\$archive" -Algorithm SHA256).Hash
    if (-not $line -or $line.Split(' ')[0] -ne $actual) {
      throw "$archive does not have its checksum"
    }

    $root = if ($env:DARTC_INSTALL) { $env:DARTC_INSTALL } else { "$HOME\.dartc" }
    $directory = Join-Path $root 'bin'
    New-Item -ItemType Directory -Force $directory | Out-Null
    # The tar of Windows: another one on the PATH may read C: as a host.
    & "$env:SystemRoot\System32\tar.exe" -xf "$temporary\$archive" -C $temporary
    if ($LASTEXITCODE -ne 0) {
      throw "tar cannot unpack $archive; unpack it from $from by hand"
    }
    Move-Item -Force "$temporary\dartc.exe" "$directory\dartc.exe"
    Write-Host "Installed dartc in $directory"

    $path = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($env:DARTC_NO_MODIFY_PATH -eq '1') {
      Write-Host "Add it to your PATH."
    } elseif (($path -split ';') -notcontains $directory) {
      [Environment]::SetEnvironmentVariable('Path', "$directory;$path", 'User')
      $env:Path = "$directory;$env:Path"
      Write-Host 'Added it to your PATH. Open a new terminal, then run: dartc --help'
    }
  } finally {
    Remove-Item -Recurse -Force $temporary
  }
}
