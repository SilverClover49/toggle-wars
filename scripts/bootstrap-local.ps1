$ErrorActionPreference = 'Stop'

$root = 'http://localhost:8000'
$base = "$root/api/v1"
$dir = Join-Path (Split-Path -Parent $PSScriptRoot) 'flagsmith'

$version = Invoke-RestMethod -Uri "$root/version/" -TimeoutSec 10
if (-not $version.experimentation_enabled) {
  throw 'Experimentation is not enabled on the local instance'
}
if ($version.self_hosted_data.has_users) {
  throw 'Local instance already has users; use the existing credentials instead'
}

$password = 'Tw@2026!Hackathon#Local'
$userBody = @{
  email = 'admin@example.com'
  password = $password
  re_password = $password
  first_name = 'Admin'
  last_name = 'User'
  superuser = $true
} | ConvertTo-Json

$user = Invoke-RestMethod -Method Post -Uri "$base/auth/users/" -Body $userBody -ContentType 'application/json' -TimeoutSec 20
$headers = @{ Authorization = "Token $($user.key)" }

$org = Invoke-RestMethod -Method Post -Uri "$base/organisations/" -Headers $headers -Body '{"name":"Toggle Wars"}' -ContentType 'application/json' -TimeoutSec 20
$project = Invoke-RestMethod -Method Post -Uri "$base/projects/" -Headers $headers -Body (@{ name = 'Streakly'; organisation = $org.id } | ConvertTo-Json) -ContentType 'application/json' -TimeoutSec 20

$environments = @()
foreach ($name in @('Development', 'Production')) {
  $environment = Invoke-RestMethod -Method Post -Uri "$base/environments/" -Headers $headers -Body (@{ name = $name; project = $project.id } | ConvertTo-Json) -ContentType 'application/json' -TimeoutSec 20
  $warehouseBody = '{"warehouse_type":"postgres","config":{"source":"flagsmith_database"}}'
  $connection = Invoke-RestMethod -Method Post -Uri "$base/environments/$($environment.api_key)/warehouse-connections/" -Headers $headers -Body $warehouseBody -ContentType 'application/json' -TimeoutSec 20
  $environments += @{
    name = $environment.name
    key = $environment.api_key
    warehouse_status = $connection.status
    id = $environment.id
  }
}

$apiKey = Invoke-RestMethod -Method Post -Uri "$base/organisations/$($org.id)/master-api-keys/" -Headers $headers -Body (@{ name = 'Flagsmith CLI'; is_admin = $true } | ConvertTo-Json) -ContentType 'application/json' -TimeoutSec 20

function Write-Utf8NoBom([string]$Value, [string]$Path) {
  [System.IO.File]::WriteAllText($Path, $Value, (New-Object System.Text.UTF8Encoding($false)))
}

$envLines = @(
  'export FLAGSMITH_API_URL=http://localhost:8000',
  "export FLAGSMITH_API_KEY_localhost_8000=$($apiKey.key)"
) -join "`n"

Write-Utf8NoBom ($envLines + "`n") (Join-Path $dir 'flagsmith.env')

$localConfig = @{
  dashboard = $root
  email = 'admin@example.com'
  password = $password
  organisation_id = $org.id
  project_id = $project.id
  environments = $environments
} | ConvertTo-Json -Depth 8

Write-Utf8NoBom $localConfig (Join-Path $dir 'local-config.json')

Write-Host "DASHBOARD: $root"
Write-Host "LOGIN: admin@example.com / $password"
foreach ($environment in $environments) {
  Write-Host "$($environment.name) key: $($environment.key) | warehouse: $($environment.warehouse_status)"
}
