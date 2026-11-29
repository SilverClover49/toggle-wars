param(
  [Parameter(Mandatory = $true)][string]$EnvironmentKey
)

$ErrorActionPreference = 'Stop'
$env:PATH += ";$env:USERPROFILE\.local\bin"

$scratch = $env:COMMANDCODE_SCRATCHPAD
if (-not $scratch) { $scratch = [System.IO.Path]::GetTempPath() }

$projectId = (Get-Content (Join-Path (Split-Path -Parent $PSScriptRoot) 'flagsmith.json') -Raw | ConvertFrom-Json).project
$flag = 'cancel_flow_save_offer'
$base = "api/v1/environments/$EnvironmentKey"
$metricFile = Join-Path $scratch 'metric.json'
$experimentFile = Join-Path $scratch 'experiment.json'

function Invoke-Api([string]$Path, [string]$Method = 'GET', [string]$BodyFile = '') {
  if ($BodyFile) {
    $raw = & flagsmith api $Path -X $Method --input $BodyFile --json
  } else {
    $raw = & flagsmith api $Path -X $Method --json
  }
  if ($LASTEXITCODE -ne 0) { throw "flagsmith api failed: $Path" }
  $text = ($raw -join "`n").Trim()
  try {
    return $text | ConvertFrom-Json
  } catch {
    throw "Non-JSON response from $Path : $($text.Substring(0, [Math]::Min(200, $text.Length)))"
  }
}

function Get-Items([string]$Path) {
  $response = Invoke-Api $Path
  if ($response.PSObject.Properties.Name -contains 'results') {
    return @($response.results)
  }
  return @($response)
}

function Write-JsonNoBom([object]$Value, [string]$Path) {
  $json = $Value | ConvertTo-Json -Depth 12
  [System.IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
}

$warehouses = @(Get-Items "$base/warehouse-connections/")
if ($warehouses.Count -eq 0) {
  throw 'No warehouse connection. Enable the Flagsmith warehouse before running this.'
}
Write-Host "Warehouse connections: $($warehouses.Count)"

$feature = Get-Items "api/v1/projects/$projectId/features/" | Where-Object { $_.name -eq $flag } | Select-Object -First 1
if (-not $feature) {
  & flagsmith feature create $flag --value control --enabled | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'Feature creation failed' }
  $feature = Get-Items "api/v1/projects/$projectId/features/" | Where-Object { $_.name -eq $flag } | Select-Object -First 1
}
if (-not $feature) { throw "Feature $flag not found after creation" }
$featureId = $feature.id
Write-Host "Feature id: $featureId"

foreach ($variant in @(@{ key = 'pause_30d'; value = 'pause_30d' }, @{ key = 'downgrade'; value = 'downgrade' })) {
  $exists = @($feature.multivariate_options) | Where-Object { $_.key -eq $variant.key }
  if (-not $exists) {
    & flagsmith feature variant add $flag --value $variant.value --key $variant.key --weight 0 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Variant creation failed: $($variant.key)" }
  }
}
$feature = Invoke-Api "api/v1/projects/$projectId/features/$featureId/"
$variants = @($feature.multivariate_options)
Write-Host "Variants: $(($variants | ForEach-Object { $_.key }) -join ', ')"

$primary = @{ name = 'subscription_retained_30d'; aggregation = 'occurrence'; direction = 'up'; definition = @{ version = 1; event = 'subscription_retained_30d' } }
$guardrail = @{ name = 'support_contact'; aggregation = 'occurrence'; direction = 'down'; definition = @{ version = 1; event = 'support_contact' } }
$metricIds = @()
foreach ($metric in @($primary, $guardrail)) {
  $match = Get-Items "$base/experiment-metrics/" | Where-Object { $_.name -eq $metric.name } | Select-Object -First 1
  if ($match) {
    $metricIds += $match.id
  } else {
    Write-JsonNoBom $metric $metricFile
    $created = Invoke-Api "$base/experiment-metrics/" -Method POST -BodyFile $metricFile
    $metricIds += $created.id
  }
}
Write-Host "Metric ids: $($metricIds -join ', ')"

$pauseId = $variants | Where-Object { $_.key -eq 'pause_30d' } | Select-Object -First 1 -ExpandProperty id
$downgradeId = $variants | Where-Object { $_.key -eq 'downgrade' } | Select-Object -First 1 -ExpandProperty id

$experiment = @{
  feature = $featureId
  name = 'Pause beats cancel'
  hypothesis = 'Replacing confirm-cancel with a 30-day pause offer raises 30-day retention without increasing support contacts by more than 1 percentage point.'
  metrics = @(@{ metric = $metricIds[0]; expected_direction = 'increase' }, @{ metric = $metricIds[1]; expected_direction = 'decrease' })
  experiment_rollout = @{
    enabled = $true
    rollout_percentage = 100
    feature_state_value = @{ type = 'string'; value = 'control' }
    multivariate_feature_state_values = @(
      @{ multivariate_feature_option = $pauseId; percentage_allocation = 33 },
      @{ multivariate_feature_option = $downgradeId; percentage_allocation = 33 }
    )
  }
}

Write-JsonNoBom $experiment $experimentFile
$createdExperiment = Invoke-Api "$base/experiments/" -Method POST -BodyFile $experimentFile
$experimentId = $createdExperiment.id
Write-Host "Experiment id: $experimentId"

$started = Invoke-Api "$base/experiments/$experimentId/start/" -Method POST
Write-Host "Experiment status: $($started.status)"
Write-Host "DASHBOARD: http://localhost:8000/project/$projectId/environment/$EnvironmentKey/experiments/$experimentId"
