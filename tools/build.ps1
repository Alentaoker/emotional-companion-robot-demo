param(
  [string]$Stage = (Join-Path $env:LOCALAPPDATA 'XiaoheBuild\HarmonyCompanion')
)

$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$stage = [IO.Path]::GetFullPath($Stage)
if ($stage.StartsWith($source + '\', [StringComparison]::OrdinalIgnoreCase) -or
    $stage.Equals($source, [StringComparison]::OrdinalIgnoreCase) -or $stage -match '[^\x20-\x7E]') {
  throw 'Stage must name a separate, ASCII-only directory for this HarmonyOS project.'
}

$hvigor = Join-Path $env:DEVECO_HOME 'tools\hvigor\bin\hvigorw.bat'
$env:JAVA_HOME = Join-Path $env:DEVECO_HOME 'jbr'
New-Item -ItemType Directory -Path $stage -Force | Out-Null

foreach ($folder in @('AppScope', 'hvigor', 'entry\src')) {
  robocopy (Join-Path $source $folder) (Join-Path $stage $folder) /E /R:1 /W:1 /NJH /NJS /NDL /NFL
  if ($LASTEXITCODE -ge 8) { throw "Unable to copy $folder" }
}
foreach ($file in @('hvigorfile.ts', 'oh-package.json5', 'entry\hvigorfile.ts', 'entry\oh-package.json5', 'entry\build-profile.json5')) {
  Copy-Item -LiteralPath (Join-Path $source $file) -Destination (Join-Path $stage $file) -Force
}
$stageProfile = Join-Path $stage 'build-profile.json5'
if (-not (Test-Path -LiteralPath $stageProfile)) {
  Copy-Item -LiteralPath (Join-Path $source 'build-profile.json5') -Destination $stageProfile
}

$artifacts = Join-Path $source 'artifacts'
New-Item -ItemType Directory -Path $artifacts -Force | Out-Null
Push-Location -LiteralPath $stage
try {
  & $hvigor assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon 2>&1 |
    Tee-Object -FilePath (Join-Path $artifacts 'build.log')
  if ($LASTEXITCODE -ne 0) { throw "Hvigor failed ($LASTEXITCODE)" }
  $output = Join-Path $stage 'entry\build\default\outputs\default'
  $signed = Join-Path $output 'entry-default-signed.hap'
  if (Test-Path -LiteralPath $signed) {
    Copy-Item -LiteralPath $signed -Destination (Join-Path $artifacts 'suiban-debug.hap') -Force
  } else {
    Copy-Item -LiteralPath (Join-Path $output 'entry-default-unsigned.hap') -Destination (Join-Path $artifacts 'suiban-debug-unsigned.hap') -Force
    Write-Warning 'Open the stage project in DevEco Studio and configure automatic debug signing before installing to a phone.'
  }
} finally {
  Pop-Location
}
