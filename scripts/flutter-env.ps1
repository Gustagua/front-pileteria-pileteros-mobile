param(
  [ValidateSet('gpg-mobile', 'gpg-web', 'gsg-web', 'gwg-web', 'clientes-web')]
  [string]$App,

  [ValidateSet('run', 'build')]
  [string]$Action,

  [ValidateSet('local', 'staging', 'production')]
  [string]$Environment,

  [ValidateSet('apk', 'appbundle', 'web')]
  [string]$BuildTarget = 'web',

  [switch]$Release
)

$ErrorActionPreference = 'Stop'

function Select-Option {
  param(
    [string]$Title,
    [string[]]$Options,
    [string]$Default
  )

  while ($true) {
    Write-Host ''
    Write-Host $Title -ForegroundColor Cyan

    for ($i = 0; $i -lt $Options.Length; $i++) {
      $marker = if ($Options[$i] -eq $Default) { ' (default)' } else { '' }
      Write-Host "[$($i + 1)] $($Options[$i])$marker"
    }

    $inputValue = Read-Host 'Selecciona una opcion'

    if ([string]::IsNullOrWhiteSpace($inputValue)) {
      return $Default
    }

    $parsed = 0
    if ([int]::TryParse($inputValue, [ref]$parsed)) {
      if ($parsed -ge 1 -and $parsed -le $Options.Length) {
        return $Options[$parsed - 1]
      }
    }

    if ($Options -contains $inputValue) {
      return $inputValue
    }

    Write-Host 'Opcion invalida. Intenta de nuevo.' -ForegroundColor Yellow
  }
}

function Select-YesNo {
  param(
    [string]$Title,
    [bool]$Default = $false
  )

  $defaultLabel = if ($Default) { 'Y' } else { 'N' }

  while ($true) {
    $inputValue = Read-Host "$Title [Y/N] (default: $defaultLabel)"

    if ([string]::IsNullOrWhiteSpace($inputValue)) {
      return $Default
    }

    switch ($inputValue.ToLower()) {
      'y' { return $true }
      'yes' { return $true }
      's' { return $true }
      'si' { return $true }
      'n' { return $false }
      'no' { return $false }
      default {
        Write-Host 'Respuesta invalida. Usa Y o N.' -ForegroundColor Yellow
      }
    }
  }
}

function Resolve-AppPath {
  param([string]$Name)

  switch ($Name) {
    'gpg-mobile' { return 'apps/pileteria/gpg-mobile' }
    'gpg-web' { return 'apps/pileteria/gpg-web' }
    'gsg-web' { return 'apps/stock/gsg-web' }
    'gwg-web' { return 'apps/trabajos/gwg-web' }
    'clientes-web' { return 'apps/clientes/web' }
    default { throw "App no soportada: $Name" }
  }
}

function Is-WebApp {
  param([string]$Name)
  return $Name -ne 'gpg-mobile'
}

function Add-DefineArgs {
  param(
    [System.Collections.Generic.List[string]]$CommandArgs,
    [string]$Key,
    [string]$Value
  )

  if ([string]::IsNullOrWhiteSpace($Value)) { return }
  # Usar formato --dart-define=K=V evita ambiguedad de parseo en shells.
  $CommandArgs.Add("--dart-define=$Key=$Value") | Out-Null
}

if ([string]::IsNullOrWhiteSpace($App)) {
  $App = Select-Option -Title 'Selecciona la app' -Options @(
    'gpg-mobile',
    'gpg-web',
    'gsg-web',
    'gwg-web',
    'clientes-web'
  ) -Default 'gpg-mobile'
}

if ([string]::IsNullOrWhiteSpace($Action)) {
  $Action = Select-Option -Title 'Selecciona la accion' -Options @(
    'run',
    'build'
  ) -Default 'run'
}

if ([string]::IsNullOrWhiteSpace($Environment)) {
  $Environment = Select-Option -Title 'Selecciona el ambiente' -Options @(
    'local',
    'staging',
    'production'
  ) -Default 'local'
}

if ($Action -eq 'build') {
  $defaultTarget = if (Is-WebApp -Name $App) { 'web' } else { 'apk' }

  $targetOptions = if (Is-WebApp -Name $App) {
    @('web')
  } else {
    @('apk', 'appbundle')
  }

  if ([string]::IsNullOrWhiteSpace($BuildTarget) -or ($targetOptions -notcontains $BuildTarget)) {
    $BuildTarget = Select-Option -Title 'Selecciona el tipo de build' -Options $targetOptions -Default $defaultTarget
  }
}

if (-not $PSBoundParameters.ContainsKey('Release')) {
  $defaultRelease = $Environment -ne 'local'
  $Release = Select-YesNo -Title 'Usar modo release' -Default $defaultRelease
}

$appPath = Resolve-AppPath -Name $App
$fullAppPath = Join-Path (Get-Location) $appPath

if (-not (Test-Path $fullAppPath)) {
  throw "No existe el path del app: $fullAppPath"
}

$envFile = Join-Path (Get-Location) 'scripts/env.local.json'
if (-not (Test-Path $envFile)) {
  throw 'Falta scripts/env.local.json. Copia scripts/env.local.example.json y completa keys.'
}

$envConfig = Get-Content $envFile -Raw | ConvertFrom-Json

$cmdArgs = New-Object 'System.Collections.Generic.List[string]'
$cmdArgs.Add('run') | Out-Null

if ($Action -eq 'build') {
  $cmdArgs.Clear()
  $cmdArgs.Add('build') | Out-Null

  if (Is-WebApp -Name $App) {
    $cmdArgs.Add('web') | Out-Null
  } else {
    if ($BuildTarget -eq 'appbundle') {
      $cmdArgs.Add('appbundle') | Out-Null
    } else {
      $cmdArgs.Add('apk') | Out-Null
    }
  }
} else {
  if (Is-WebApp -Name $App) {
    $cmdArgs.Add('-d') | Out-Null
    $cmdArgs.Add('chrome') | Out-Null
  }
}

if ($Release) {
  $cmdArgs.Add('--release') | Out-Null
}

$buildMode = if ($Release) { 'release' } else { 'debug' }

Add-DefineArgs -CommandArgs $cmdArgs -Key 'GUSTAGUA_ENV' -Value $Environment

if ($Environment -eq 'staging') {
  Add-DefineArgs -CommandArgs $cmdArgs -Key 'SUPABASE_URL_STAGING' -Value $envConfig.SUPABASE_URL_STAGING
  Add-DefineArgs -CommandArgs $cmdArgs -Key 'SUPABASE_PUBLISHABLE_KEY_STAGING' -Value $envConfig.SUPABASE_PUBLISHABLE_KEY_STAGING
  Add-DefineArgs -CommandArgs $cmdArgs -Key 'SUPABASE_ANON_KEY_STAGING' -Value $envConfig.SUPABASE_ANON_KEY_STAGING
}

if ($Environment -eq 'production') {
  Add-DefineArgs -CommandArgs $cmdArgs -Key 'SUPABASE_URL_PROD' -Value $envConfig.SUPABASE_URL_PROD
  Add-DefineArgs -CommandArgs $cmdArgs -Key 'SUPABASE_PUBLISHABLE_KEY_PROD' -Value $envConfig.SUPABASE_PUBLISHABLE_KEY_PROD
  Add-DefineArgs -CommandArgs $cmdArgs -Key 'SUPABASE_ANON_KEY_PROD' -Value $envConfig.SUPABASE_ANON_KEY_PROD
}

Write-Host "Ejecutando en $appPath" -ForegroundColor Cyan
Write-Host "Ambiente: $Environment | Modo: $buildMode" -ForegroundColor Cyan
if ($Environment -eq 'production' -and -not $Release) {
  Write-Host 'Aviso: ejecutando en DEBUG contra endpoint de PRODUCTION.' -ForegroundColor Yellow
}
Write-Host "flutter $($cmdArgs -join ' ')" -ForegroundColor DarkGray

# Para gpg-mobile: resolver adb y configurar dispositivo antes de correr.
if ($App -eq 'gpg-mobile') {
  $adbExe = Get-Command adb -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source
  if (-not $adbExe) {
    $candidates = @(
      "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
      "$env:USERPROFILE\AppData\Local\Android\Sdk\platform-tools\adb.exe",
      (Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Genymobile.scrcpy*" -Recurse -Filter "adb.exe" -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName)
    )
    $adbExe = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
  }
  if ($adbExe) {
    if ($Environment -eq 'local') {
      Write-Host "Configurando tunnel ADB para Supabase local (adb reverse tcp:54321 tcp:54321)..." -ForegroundColor DarkGray
      & $adbExe reverse tcp:54321 tcp:54321 | Out-Null
    }
    # Silenciar tag de WorkManager que genera ruido en todos los ambientes
    & $adbExe shell setprop log.tag.WM-NetworkStateTracker SUPPRESS | Out-Null
  } else {
    Write-Host '[WARN] adb no encontrado. Tunnel omitido — Supabase local puede no ser alcanzable.' -ForegroundColor Yellow
  }
}

Push-Location $fullAppPath
try {
  & flutter @cmdArgs
} finally {
  Pop-Location
}
