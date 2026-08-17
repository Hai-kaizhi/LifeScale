# LifeScale setup helper: generate strong random secrets into .env
# (replaces ChangeMe_* placeholders; called by scripts\setup.bat)
$ErrorActionPreference = "Stop"

$envFile = Join-Path $PSScriptRoot "..\.env"
if (-not (Test-Path $envFile)) {
  Write-Error ".env not found: $envFile (run setup.bat from repo root)"
  exit 1
}

$content = Get-Content $envFile -Raw -Encoding UTF8

function New-RandomString([int]$length = 24) {
  $bytes = New-Object byte[] $length
  [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
  $chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
  -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

$content = $content -replace 'ChangeMe_MYSQL_PASSWORD', (New-RandomString 24)
$content = $content -replace 'ChangeMe_MYSQL_ROOT_PASSWORD', (New-RandomString 24)
$content = $content -replace 'ChangeMe_JWT_SECRET', (New-RandomString 48)
$content = $content -replace 'ChangeMe_MINIO_ROOT_PASSWORD', (New-RandomString 24)
$content = $content -replace 'ChangeMe_MINIO_SECRET_KEY', (New-RandomString 24)

Set-Content $envFile $content -Encoding UTF8
Write-Host "Secrets generated and written to .env"
