param([string]$ProjectRoot = ".")

# ASCII-only output: Windows PowerShell 5.1 mis-decodes UTF-8 without BOM.
$root = (Resolve-Path $ProjectRoot).Path
$errors = @()

$forbidden = @("*.p12", "*.cer", "*.p7b", "*.keystore", "*.jks", "*.pem")
foreach ($pattern in $forbidden) {
  $hits = Get-ChildItem -Path $root -Recurse -Filter $pattern -File -ErrorAction SilentlyContinue |
          Where-Object { $_.FullName -notmatch "\\(build|\.hvigor|oh_modules)\\" }
  foreach ($h in $hits) { $errors += "Signing material found: $($h.FullName)" }
}

$bps = Get-ChildItem -Path $root -Recurse -Filter "build-profile.json5" -File -ErrorAction SilentlyContinue |
       Where-Object { $_.FullName -notmatch "\\(build|oh_modules)\\" }
foreach ($bp in $bps) {
  $text = Get-Content $bp.FullName -Raw
  if ($text -match '"signingConfig"\s*:' -or $text -match '"signingConfigs"\s*:\s*\[\s*[^\]\s]') {
    $errors += "signingConfig referenced: $($bp.FullName)"
  }
}

$etsDir = Join-Path $root "entry\src\main\ets"
$srcFiles = Get-ChildItem -Path $etsDir -Recurse -Filter "*.ets" -File -ErrorAction SilentlyContinue
foreach ($f in $srcFiles) {
  $t = Get-Content $f.FullName -Raw
  if ($t -match 'password\s*=\s*"[^"]{4,}"' -or $t -match 'accessToken\s*=\s*"[^"]{8,}"') {
    $errors += "Possible hardcoded credential: $($f.FullName)"
  }
}

$hapDir = Join-Path $root "entry\build\default\outputs\default"
$signed = Get-ChildItem -Path $hapDir -Filter "*signed*.hap" -File -ErrorAction SilentlyContinue |
          Where-Object { $_.Name -notlike "*unsigned*" }
foreach ($s in $signed) { $errors += "Signed HAP found in output: $($s.Name)" }

if ($errors.Count -gt 0) {
  $errors | ForEach-Object { Write-Host "[FAIL] $_" }
  exit 1
}
Write-Host "[OK] No signing config, no certificate, no credentials. Output is unsigned HAP."
exit 0
