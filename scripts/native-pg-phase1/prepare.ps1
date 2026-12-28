param(
  [Parameter(Mandatory=$true)]
  [ValidateNotNullOrEmpty()]
  [string]$PostgresBinDirectory,

  [ValidateRange(1024,65535)]
  [int]$Port = 55439
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$required = @('initdb.exe','pg_ctl.exe','psql.exe','createdb.exe')
foreach ($name in $required) {
  $path = Join-Path $PostgresBinDirectory $name
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    throw "Required PostgreSQL binary not found: $path"
  }
}

$probe = [System.Net.Sockets.TcpClient]::new()
try {
  $probe.Connect('127.0.0.1',$Port)
  throw "Port $Port is already accepting local TCP connections. Choose another unused port."
} catch [System.Net.Sockets.SocketException] {
  # No listener answered. initdb/pg_ctl will bind only to 127.0.0.1.
} finally {
  $probe.Dispose()
}

$workRoot = Join-Path $env:TEMP ('fk-phase1-native-pg-' + [guid]::NewGuid().ToString('N'))
$dataDirectory = Join-Path $workRoot 'data'
$logFile = Join-Path $workRoot 'postgres.log'
New-Item -ItemType Directory -Path $workRoot | Out-Null

function Invoke-PgTool([string]$Tool,[string[]]$Arguments) {
  & (Join-Path $PostgresBinDirectory $Tool) @Arguments
  if ($LASTEXITCODE -ne 0) { throw "$Tool failed with exit code $LASTEXITCODE" }
}

try {
  Invoke-PgTool 'initdb.exe' @('-D',$dataDirectory,'-U','phase1_admin','--encoding=UTF8','--locale=C','--auth-local=trust','--auth-host=trust','--no-instructions')
  Invoke-PgTool 'pg_ctl.exe' @('-D',$dataDirectory,'-l',$logFile,'-o',"-h 127.0.0.1 -p $Port -c listen_addresses=127.0.0.1",'-w','start')

  $psql = Join-Path $PostgresBinDirectory 'psql.exe'
  $createdb = Join-Path $PostgresBinDirectory 'createdb.exe'
  & $createdb -h 127.0.0.1 -p $Port -U phase1_admin phase1_native_verify
  if ($LASTEXITCODE -ne 0) { throw "createdb failed with exit code $LASTEXITCODE" }

  $connection = @('-X','-h','127.0.0.1','-p',"$Port",'-U','phase1_admin','-d','phase1_native_verify','-v','ON_ERROR_STOP=1')
  & $psql @connection -f (Join-Path $PSScriptRoot 'bootstrap.sql')
  if ($LASTEXITCODE -ne 0) { throw "Supabase compatibility bootstrap failed with exit code $LASTEXITCODE" }

  $migrationFiles = @(
    'backend/supabase/migrations/202612180001_platform_core.sql',
    'backend/supabase/migrations/202612280001_phase1_domain_tables.sql',
    'backend/supabase/migrations/202612280002_phase1_finance_rpcs.sql',
    'backend/supabase/migrations/202612280003_phase1_member_governance_rpcs.sql',
    'backend/supabase/migrations/202612280004_phase1_membership_policy_access.sql',
    'backend/supabase/migrations/202612280005_phase1_receipt_helper_fix.sql',
    'backend/supabase/migrations/202612280006_phase1_snapshot_trigger_fix.sql',
    'backend/supabase/migrations/202612280007_phase1_authorization_helper_privileges.sql',
    'backend/supabase/migrations/202612280008_phase1_membership_read_scope.sql'
  )
  foreach ($relative in $migrationFiles) {
    $file = Join-Path $repoRoot $relative
    Write-Host "Applying $relative"
    & $psql @connection -f $file
    if ($LASTEXITCODE -ne 0) { throw "Migration failed: $relative (exit $LASTEXITCODE). Cluster retained at $workRoot for inspection." }
    if ($relative -eq 'backend/supabase/migrations/202612280001_phase1_domain_tables.sql') {
      Write-Host 'Checking identity sequence inventory and effective ACLs after migration 001'
      & $psql @connection -f (Join-Path $PSScriptRoot 'verify-sequence-acls.sql')
      if ($LASTEXITCODE -ne 0) { throw "Sequence ACL checkpoint failed after $relative (exit $LASTEXITCODE). Cluster retained at $workRoot for inspection." }
    }
    if ($relative -eq 'backend/supabase/migrations/202612280002_phase1_finance_rpcs.sql' -or
        $relative -eq 'backend/supabase/migrations/202612280007_phase1_authorization_helper_privileges.sql') {
      Write-Host "Checking internal authorization helper privileges after $relative"
      & $psql @connection -f (Join-Path $PSScriptRoot 'verify-auth-helper-privileges.sql')
      if ($LASTEXITCODE -ne 0) { throw "Authorization helper checkpoint failed after $relative (exit $LASTEXITCODE). Cluster retained at $workRoot for inspection." }
    }
  }

  Write-Host ''
  Write-Host 'Disposable local cluster and migrations are ready.'
  Write-Host "Version: $(& (Join-Path $PostgresBinDirectory 'postgres.exe') --version)"
  Write-Host "Port: $Port (bound to 127.0.0.1 only)"
  Write-Host "Database: phase1_native_verify"
  Write-Host "Data directory: $dataDirectory"
  Write-Host "Migration log: $logFile"
  Write-Host "Run tests: & '$psql' -X -h 127.0.0.1 -p $Port -U phase1_admin -d phase1_native_verify -v ON_ERROR_STOP=1 -f '$PSScriptRoot\verify.sql'"
  Write-Host "Stop cluster: & '$(Join-Path $PostgresBinDirectory 'pg_ctl.exe')' -D '$dataDirectory' -m fast -w stop"
  Write-Host 'The cluster is intentionally retained for inspection; do not point this script at a non-disposable server.'
} catch {
  Write-Error $_
  Write-Host "Temporary work directory: $workRoot"
  throw
}
