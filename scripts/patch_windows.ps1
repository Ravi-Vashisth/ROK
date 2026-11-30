param(
  [switch]$FinalizeBundle,
  [switch]$BuildInstaller,
  [string]$PfxPath = "",
  [string]$PfxPassword = ""
)

$ErrorActionPreference = 'Stop'

function Find-SignTool {
  $candidates = Get-ChildItem -Path "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending
  if ($candidates -and $candidates.Count -gt 0) {
    return $candidates[0].FullName
  }
  $cmd = Get-Command "signtool.exe" -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  return $null
}

function Invoke-CodeSignIfConfigured {
  param([string]$TargetPath)
  if ([string]::IsNullOrWhiteSpace($PfxPath) -or -not (Test-Path $PfxPath)) {
    return
  }
  $signTool = Find-SignTool
  if (-not $signTool) {
    Write-Warning "signtool.exe not found on runner; skipping Authenticode signing for $TargetPath."
    return
  }
  Write-Host "Authenticode signing $TargetPath..."
  $signArgs = @('sign', '/fd', 'SHA256', '/tr', 'http://timestamp.digicert.com', '/td', 'SHA256', '/f', $PfxPath)
  if (-not [string]::IsNullOrEmpty($PfxPassword)) {
    $signArgs += @('/p', $PfxPassword)
  }
  $signArgs += $TargetPath
  & $signTool @signArgs
  if ($LASTEXITCODE -ne 0) {
    throw "signtool.exe failed with exit code $LASTEXITCODE for $TargetPath"
  }
}

if (-not $FinalizeBundle) {
  $win32WindowPath = "windows\runner\win32_window.cpp"
  if (Test-Path $win32WindowPath) {
    $content = Get-Content -Raw -Path $win32WindowPath -Encoding UTF8
    if ($content -notmatch 'WM_GETMINMAXINFO') {
      Write-Host "Patching $win32WindowPath with DPI-aware minimum window size (420x560)..."
      $minMaxCase = @"
    case WM_GETMINMAXINFO: {
      MINMAXINFO* minMaxInfo = reinterpret_cast<MINMAXINFO*>(lparam);
      UINT dpi = GetDpiForWindow(hwnd);
      if (dpi == 0) dpi = 96;
      minMaxInfo->ptMinTrackSize.x = MulDiv(420, dpi, 96);
      minMaxInfo->ptMinTrackSize.y = MulDiv(560, dpi, 96);
      return 0;
    }

    case WM_DESTROY:
"@
      if ($content -match 'case WM_DESTROY:') {
        $patched = $content -replace 'case WM_DESTROY:', $minMaxCase
        Set-Content -Path $win32WindowPath -Value $patched -Encoding UTF8
        Write-Host "Successfully added WM_GETMINMAXINFO guard to $win32WindowPath."
      } else {
        Write-Warning "Could not locate case WM_DESTROY in $win32WindowPath; skipping min-size patch."
      }
    }
  }
} else {
  $releaseDir = "build\windows\x64\runner\Release"
  if (Test-Path $releaseDir) {
    $exeFiles = Get-ChildItem -Path $releaseDir -Filter "*.exe"
    if ($exeFiles.Count -eq 0) {
      throw "No .exe executable found in $releaseDir!"
    }
    foreach ($exe in $exeFiles) {
      Invoke-CodeSignIfConfigured -TargetPath $exe.FullName
    }

    $readmePath = Join-Path $releaseDir "README_RUNTIME.txt"
    $readmeContent = @"
Offline Billing & Invoicing Desktop Suite (Windows x64)
========================================================

1. Distribution: Keep all files in this folder together (including *.dll and the data\ directory) when moving or running the application.
2. Runtime Prerequisite: Requires Windows 10/11 (64-bit) and the Microsoft Visual C++ 2015-2022 Redistributable (x64):
   https://aka.ms/vs/17/release/vc_redist.x64.exe
3. Local Data Storage: All invoices, clients, expenses, and settings are stored offline in your local Windows AppData SQLite ledger. Use Settings -> Database Backup to export JSON snapshots.
"@
    Set-Content -Path $readmePath -Value $readmeContent -Encoding UTF8
    Write-Host "Bundled Windows runtime guide at $readmePath."

    if ($BuildInstaller) {
      $isccCmd = Get-Command "iscc.exe" -ErrorAction SilentlyContinue
      $isccPath = if ($isccCmd) { $isccCmd.Source } elseif (Test-Path "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe") { "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" } else { $null }
      if ($isccPath) {
        $primaryExe = $exeFiles[0].Name
        $vcRedistStage = "build\windows\vc_redist.x64.exe"
        $hasVcRedist = $false
        $prevProgress = $ProgressPreference
        try {
          Write-Host "Fetching Microsoft VC++ 2015-2022 x64 Redistributable for installer bundle..."
          $ProgressPreference = 'SilentlyContinue'
          Invoke-WebRequest -Uri "https://aka.ms/vs/17/release/vc_redist.x64.exe" -OutFile $vcRedistStage -TimeoutSec 45 -UseBasicParsing
          if ((Test-Path $vcRedistStage) -and ((Get-Item $vcRedistStage).Length -gt 1000000)) {
            $hasVcRedist = $true
          }
        } catch {
          Write-Warning "Could not download vc_redist.x64.exe ($_); building Inno Setup installer without bundled redistributable."
        } finally {
          $ProgressPreference = $prevProgress
        }

        $vcFilesLine = if ($hasVcRedist) { "Source: `"$((Resolve-Path $vcRedistStage).Path)`"; DestDir: `"{tmp}`"; Flags: deleteafterinstall" } else { "" }
        $vcRunLine = if ($hasVcRedist) { "Filename: `"{tmp}\vc_redist.x64.exe`"; Parameters: `"/install /quiet /norestart`"; StatusMsg: `"Installing Microsoft Visual C++ Runtime...`"; Flags: waituntilterminated" } else { "" }
        $releaseAbs = (Resolve-Path $releaseDir).Path
        $outputAbs = (Resolve-Path ".").Path
        $issPath = "build\windows\billing_app_installer.iss"
        $issContent = @"
[Setup]
AppName=Offline Billing Suite
AppVersion=1.0.0
DefaultDirName={autopf}\OfflineBillingSuite
DefaultGroupName=Offline Billing Suite
OutputDir=$outputAbs
OutputBaseFilename=billing_app_windows_setup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest

[Files]
Source: "$releaseAbs\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
$vcFilesLine

[Icons]
Name: "{group}\Offline Billing Suite"; Filename: "{app}\$primaryExe"
Name: "{autodesktop}\Offline Billing Suite"; Filename: "{app}\$primaryExe"

[Run]
$vcRunLine
Filename: "{app}\$primaryExe"; Description: "Launch Offline Billing Suite"; Flags: nowait postinstall skipifsilent
"@
        Set-Content -Path $issPath -Value $issContent -Encoding UTF8
        & $isccPath /Q $issPath
        if ($LASTEXITCODE -eq 0 -and (Test-Path "billing_app_windows_setup.exe")) {
          Invoke-CodeSignIfConfigured -TargetPath (Resolve-Path "billing_app_windows_setup.exe").Path
          Write-Host "Generated Windows installer: billing_app_windows_setup.exe"
        } else {
          Write-Warning "Inno Setup compilation failed; portable zip package remains available."
        }
      } else {
        Write-Host "ISCC.exe not installed on runner; skipping optional Inno Setup installer."
      }
    }
  }
}
