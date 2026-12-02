param(
  [Parameter(Mandatory=$true)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$BaseVersion,
  [string]$ISCC = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$version = [regex]::Match((Get-Content "$root/pubspec.yaml" -Raw), '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$')
if (!$version.Success) { throw 'Missing release version' }
$appVersion = $version.Groups[1].Value
$appBuild = $version.Groups[2].Value
if ([version]$BaseVersion -ge [version]$appVersion) { throw 'The delta base must precede the target' }

$app = "$root/build/windows/x64/runner/Release"
$output = (Resolve-Path "$root/dist/windows").Path
$workspace = Join-Path $env:RUNNER_TEMP 'naku-windows-delta'
New-Item -ItemType Directory -Path $workspace | Out-Null
$tag = "v$BaseVersion-windows"
$release = gh api "repos/NakuTop/NAKU-Player/releases/tags/$tag" | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $release.draft -or $release.prerelease -or $release.tag_name -ne $tag) {
  throw "Cannot resolve Windows release $tag"
}
function Get-BaselineAsset([string]$Name) {
  $found = @($release.assets | Where-Object name -eq $Name)
  if ($found.Count -ne 1) { throw "Expected exactly one prior asset named $Name" }
  $asset = $found[0]
  if ($asset.digest -notmatch '^sha256:[a-f0-9]{64}$' -or
      $asset.browser_download_url -ne "https://github.com/NakuTop/NAKU-Player/releases/download/$tag/$Name") {
    throw "Invalid baseline release metadata for $Name"
  }
  $filename = Join-Path $workspace $Name
  Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $filename
  if ((Get-Item -LiteralPath $filename).Length -ne $asset.size -or
      (Get-FileHash -LiteralPath $filename -Algorithm SHA256).Hash -ne $asset.digest.Substring(7)) {
    throw "Baseline asset verification failed for $Name"
  }
  return $filename
}
$portable = Get-BaselineAsset "NAKUPlayer-$BaseVersion-Windows-x64-portable.zip"
$baseSetup = Get-BaselineAsset "NAKUPlayer-$BaseVersion-Windows-x64-Setup.exe"
$stage = Join-Path $workspace 'staged'
$baseHash = (Get-FileHash -LiteralPath $portable -Algorithm SHA256).Hash.ToLowerInvariant()
python "$PSScriptRoot/package_windows_delta.py" --baseline $portable --sha256 $baseHash --target $app --output $stage
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare changed files' }
& $ISCC "/DDeltaRoot=$stage" "/DOutputDir=$output" "/DBaseVersion=$BaseVersion" "/DAppVersion=$appVersion" "/DAppBuild=$appBuild" "$root/windows/delta_installer.iss"
if ($LASTEXITCODE -ne 0) { throw 'Differential installer compilation failed' }
$delta = Get-Item "$output/NAKUPlayer-$appVersion-Windows-x64-from-$BaseVersion-Delta-Setup.exe"
$full = Get-Item "$output/NAKUPlayer-$appVersion-Windows-x64-Setup.exe"
if ($delta.Length -ge $full.Length) { throw 'The delta is not smaller than the full installer' }
Write-Output "Differential installer $($delta.Length) bytes / full installer $($full.Length) bytes"

function Invoke-NakuSetup([string]$File, [string]$Directory, [string]$Log) {
  $process = Start-Process -FilePath $File -ArgumentList @(
    '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/NOICONS',
    "/DIR=`"$Directory`"", "/LOG=`"$workspace\$Log`""
  ) -Wait -PassThru
  return $process.ExitCode
}

$installDir = Join-Path $workspace 'legacy install'
$exit = Invoke-NakuSetup $baseSetup $installDir 'legacy-install.log'
if ($exit -ne 0) { throw "Published baseline install failed: $exit" }
$media = Join-Path $installDir 'data/app.so'
$backup = Join-Path $workspace 'original-app.so'
Copy-Item -LiteralPath $media -Destination $backup
Add-Content -LiteralPath $media -Value 'invalid delta base fixture'
$before = (Get-FileHash -LiteralPath "$installDir/NAKUPlayer.exe").Hash
$rejected = Invoke-NakuSetup $delta.FullName $installDir 'rejected-base.log'
if ($rejected -eq 0 -or (Get-FileHash -LiteralPath "$installDir/NAKUPlayer.exe").Hash -ne $before) {
  throw 'Differential installer accepted or modified a mismatched base'
}
Copy-Item -LiteralPath $backup -Destination $media -Force
$exit = Invoke-NakuSetup $delta.FullName $installDir 'differential-install.log'
if ($exit -ne 0) {
  Get-Content "$workspace/differential-install.log" -Tail 35
  throw "Differential installer failed: $exit"
}
Get-ChildItem -LiteralPath $app -File -Recurse | Where-Object Extension -notin @('.pdb','.lib','.exp') | ForEach-Object {
  $relative = [System.IO.Path]::GetRelativePath($app, $_.FullName)
  $actual = (Get-FileHash -LiteralPath (Join-Path $installDir $relative)).Hash
  if ($actual -ne (Get-FileHash -LiteralPath $_.FullName).Hash) {
    throw "Reconstructed installation differs at $relative"
  }
}
$process = Start-Process -FilePath "$installDir/NAKUPlayer.exe" -WorkingDirectory $installDir -PassThru
try {
  Start-Sleep -Seconds 12
  $process.Refresh()
  if ($process.HasExited) { throw "Updated application exited during startup: $($process.ExitCode)" }
  Write-Output "Published $BaseVersion → $appVersion differential installation matched the full app and started."
} finally {
  if (!$process.HasExited) { Stop-Process -Id $process.Id -Force }
}
