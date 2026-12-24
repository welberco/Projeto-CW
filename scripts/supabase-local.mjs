import { spawnSync } from 'node:child_process'
import { writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const scriptDirectory = path.dirname(fileURLToPath(import.meta.url))
const projectRoot = path.resolve(scriptDirectory, '..')
const supabaseCli = path.join(
  projectRoot,
  'node_modules',
  'supabase',
  'dist',
  'supabase.js',
)
const generatedTypesPath = path.join(
  projectRoot,
  'src',
  'infrastructure',
  'supabase',
  'database.types.ts',
)
const w3cConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w3c-concurrency-test.mjs',
)
const w3dConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w3d-concurrency-test.mjs',
)
const w3dRunnerTestScript = path.join(
  projectRoot,
  'scripts',
  'w3d-runner-test.mjs',
)
const w3eAdversarialTestScript = path.join(
  projectRoot,
  'scripts',
  'w3e-adversarial-test.mjs',
)
const w4aConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w4a-concurrency-test.mjs',
)
const w4bConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w4b-concurrency-test.mjs',
)
const w4cConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w4c-concurrency-test.mjs',
)
const w4c3ConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w4c3-concurrency-test.mjs',
)
const w5aConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w5a-authorization-rollout-concurrency-test.mjs',
)
const w5b2ConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w5b2-asset-type-concurrency-test.mjs',
)
const w5b3ConcurrencyScript = path.join(
  projectRoot,
  'scripts',
  'w5b3-asset-concurrency-test.mjs',
)
const expectedMigrationVersions = [
  '20260909000000',
  '20260910000000',
  '20260910001000',
  '20260910002000',
  '20260910003000',
  '20260910004000',
  '20260914000000',
  '20260914001000',
  '20260914002000',
  '20260914003000',
  '20260914004000',
  '20260914005000',
  '20260914006000',
  '20260914007000',
  '20260914008000',
  '20260914009000',
  '20260915000000',
  '20260915001000',
  '20260915002000',
  '20260915003000',
  '20260916000000',
  '20260917000000',
  '20260917001000',
  '20260918000000',
  '20260918001000',
  '20260918002000',
  '20260928000000',
  '20260928001000',
  '20260928002000',
  '20260928003000',
  '20260928004000',
]
const expectedPublicTables = [
  'app_users',
  'tenants',
  'tenant_memberships',
  'tenant_invitations',
  'tenant_entitlements',
  'audit_events',
  'permission_catalog',
  'tenant_profiles',
  'tenant_profile_permissions',
  'tenant_permission_overrides',
  'history_entries',
  'location_types',
  'locations',
  'cost_centers',
  'sectors',
  'teams',
  'team_memberships',
  'maintenance_categories',
  'maintenance_subcategories',
  'maintenance_reasons',
  'document_types',
  'checklist_templates',
  'checklist_template_items',
  'asset_types',
  'asset_type_revisions',
  'assets',
  'asset_identifiers',
]
const expectedPrivateTables = [
  'outbox_events',
  'command_idempotency',
  'event_handler_receipts',
  'worker_handler_controls',
  'authorization_profile_rollouts',
  'catalog_templates',
  'catalog_template_entries',
  'catalog_template_applications',
  'asset_code_allocators',
]
const supportedCommands = new Set(['start', 'stop', 'reset', 'types', 'smoke'])

const command = process.argv[2]

if (
  process.argv.length !== 3 ||
  command === undefined ||
  !supportedCommands.has(command)
) {
  fail('Uso: node scripts/supabase-local.mjs <start|stop|reset|types|smoke>')
}

const localEnvironment = {
  ...process.env,
  DO_NOT_TRACK: '1',
  SUPABASE_TELEMETRY_DISABLED: '1',
}

function runLocal(args, options = {}) {
  const result = spawnSync(process.execPath, [supabaseCli, ...args], {
    cwd: projectRoot,
    env: localEnvironment,
    encoding: 'utf8',
    stdio: 'pipe',
  })

  if (result.error !== undefined) {
    fail(result.error.message)
  }

  const output = `${result.stdout ?? ''}${result.stderr ?? ''}`
  const cliReportedError = output.includes('"_tag":"Error"')

  if (result.status !== 0 || cliReportedError) {
    process.stdout.write(result.stdout ?? '')
    process.stderr.write(result.stderr ?? '')
    if (process.env.GITHUB_ACTIONS === 'true') {
      const lines = output
        .split('\n')
        .map((line) => line.trim())
        .filter(
          (line) =>
            line.length > 0 &&
            !/^(Status: Downloaded|public\.ecr\.aws|Digest:|Pulling|Downloading|Extracting|Waiting|Verifying|Pull complete|Already exists)/.test(
              line,
            ),
        )
      const relevant = lines.filter((line) =>
        /not ok|Failed|failed|FAIL|error|Error|Result:|Tests=|Dubious|Bail out/.test(
          line,
        ),
      )
      const tail = [...relevant.slice(-20), ...lines.slice(-8)]
        .join(' | ')
        .slice(-3000)
      const annotation = tail
        .replaceAll('%', '%25')
        .replaceAll('\r', '%0D')
        .replaceAll('\n', '%0A')
      process.stdout.write(
        `::error title=CW ERP V2 DB smoke command failed::supabase ${args.join(' ')} :: ${annotation}\n`,
      )
    }

    process.exit(result.status === 0 ? 1 : (result.status ?? 1))
  }

  if (!options.capture) {
    process.stdout.write(result.stdout ?? '')
    process.stderr.write(result.stderr ?? '')
  }

  return result.stdout ?? ''
}

function assertLocalRuntime() {
  const result = spawnSync(
    'docker',
    ['info', '--format', '{{.ServerVersion}}'],
    {
      cwd: projectRoot,
      encoding: 'utf8',
      stdio: 'pipe',
    },
  )

  if (result.error !== undefined || result.status !== 0) {
    fail(
      'LOCAL_RUNTIME_BLOCKER: Docker compatível não está instalado ou acessível.',
    )
  }
}

function runLocalNodeScript(scriptPath) {
  phase(`script ${path.basename(scriptPath)}`)
  const result = spawnSync(process.execPath, [scriptPath], {
    cwd: projectRoot,
    env: localEnvironment,
    encoding: 'utf8',
    stdio: 'pipe',
  })

  if (result.error !== undefined || result.status !== 0) {
    process.stdout.write(result.stdout ?? '')
    process.stderr.write(result.stderr ?? result.error?.message ?? '')
    if (process.env.GITHUB_ACTIONS === 'true') {
      const tail = `${result.stdout ?? ''}\n${result.stderr ?? result.error?.message ?? ''}`
        .split('\n')
        .map((line) => line.trim())
        .filter((line) => line.length > 0)
        .slice(-15)
        .join(' | ')
        .slice(-3000)
      const annotation = tail
        .replaceAll('%', '%25')
        .replaceAll('\r', '%0D')
        .replaceAll('\n', '%0A')
      process.stdout.write(
        `::error title=CW ERP V2 DB smoke script failed::${path.basename(scriptPath)} :: ${annotation}\n`,
      )
    }
    process.exit(result.status ?? 1)
  }

  process.stdout.write(result.stdout ?? '')
  process.stderr.write(result.stderr ?? '')
}

function fail(message) {
  process.stderr.write(`${message}\n`)
  if (process.env.GITHUB_ACTIONS === 'true') {
    const annotation = message
      .replaceAll('%', '%25')
      .replaceAll('\r', '%0D')
      .replaceAll('\n', '%0A')
    process.stdout.write(`::error title=CW ERP V2 DB smoke::${annotation}\n`)
  }
  process.exit(1)
}

function phase(name) {
  process.stdout.write(`DB_SMOKE_PHASE: ${name}\n`)
  if (process.env.GITHUB_ACTIONS === 'true') {
    process.stdout.write(`::notice title=CW ERP V2 DB smoke::${name}\n`)
  }
}

if (command !== 'stop') {
  assertLocalRuntime()
}

switch (command) {
  case 'start':
    runLocal(['start'], { capture: true })
    process.stdout.write('Supabase local iniciado sem expor credenciais.\n')
    break
  case 'stop':
    runLocal(['stop'])
    break
  case 'reset':
    runLocal(['db', 'reset', '--local', '--no-seed'])
    break
  case 'types': {
    const generatedTypes = runLocal(
      ['gen', 'types', 'typescript', '--local', '--schema', 'public'],
      { capture: true },
    )

    if (generatedTypes.trim().length === 0) {
      fail('O Supabase CLI não produziu tipos a partir do banco local.')
    }

    const normalizedGeneratedTypes = `${generatedTypes.trimEnd()}\n`

    writeFileSync(generatedTypesPath, normalizedGeneratedTypes, 'utf8')
    process.stdout.write(
      'database.types.ts gerado pelo Supabase CLI a partir do banco local.\n',
    )
    break
  }
  case 'smoke': {
    phase('db lint public')
    runLocal(['db', 'lint', '--local', '--schema', 'public', '--level', 'error'])
    phase('db lint private')
    runLocal(['db', 'lint', '--local', '--schema', 'private', '--level', 'error'])

    phase('migration list')
    const migrations = runLocal(['migration', 'list', '--local'], {
      capture: true,
    })

    for (const migrationVersion of expectedMigrationVersions) {
      if (!migrations.includes(migrationVersion)) {
        fail(`Migration ${migrationVersion} ausente no banco local.`)
      }
    }

    phase('dump public schema')
    const publicSchema = runLocal(
      ['db', 'dump', '--local', '--schema', 'public'],
      { capture: true },
    )

    for (const tableName of expectedPublicTables) {
      const createTablePattern = new RegExp(
        `CREATE\\s+TABLE(?:\\s+IF\\s+NOT\\s+EXISTS)?\\s+(?:"?public"?\\.)"?${tableName}"?\\s*\\(`,
        'iu',
      )

      if (!createTablePattern.test(publicSchema)) {
        fail(`Tabela W1A public.${tableName} ausente no banco local.`)
      }
    }

    phase('dump private schema')
    const privateSchema = runLocal(
      ['db', 'dump', '--local', '--schema', 'private'],
      { capture: true },
    )

    for (const tableName of expectedPrivateTables) {
      const createTablePattern = new RegExp(
        `CREATE\\s+TABLE(?:\\s+IF\\s+NOT\\s+EXISTS)?\\s+(?:"?private"?\\.)"?${tableName}"?\\s*\\(`,
        'iu',
      )

      if (!createTablePattern.test(privateSchema)) {
        fail(`Tabela W3B private.${tableName} ausente no banco local.`)
      }
    }

    phase('pgTAP tests')
    runLocal([
      'test',
      'db',
      '--local',
      'supabase/tests/w1a_constraints.sql',
      'supabase/tests/w1a_rls.sql',
      'supabase/tests/w1b_auth_bootstrap_invitations.sql',
      'supabase/tests/w1c_tenant_context.sql',
      'supabase/tests/w1e_identity_tenant_hardening.sql',
      'supabase/tests/w2a_authorization_catalog.sql',
      'supabase/tests/w2b_profiles_overrides_provisioning.sql',
      'supabase/tests/w2c_authorization_engine.sql',
      'supabase/tests/w2d_authorization_projection.sql',
      'supabase/tests/w2e_authorization_hardening.sql',
      'supabase/tests/w3a_audit_history.sql',
      'supabase/tests/w3b_event_outbox.sql',
      'supabase/tests/w3c_idempotency_handler_contract.sql',
      'supabase/tests/w3d_delivery_runtime.sql',
      'supabase/tests/w3e_history_outbox_hardening.sql',
      'supabase/tests/w4a_structural_catalog_foundation.sql',
      'supabase/tests/w4b_authorization_contract_rollout.sql',
      'supabase/tests/w4b_team_domain_scope.sql',
      'supabase/tests/w4c_authorization_contract_rollout.sql',
      'supabase/tests/w4c_maintenance_taxonomy_template.sql',
      'supabase/tests/w4c_supporting_catalog_skeletons.sql',
      'supabase/tests/w4d_team_member_candidate_lookup.sql',
      'supabase/tests/w5a_authorization_contract_rollout.sql',
      'supabase/tests/w5b_asset_domain_hierarchy.sql',
      'supabase/tests/w5b_asset_type_vertical.sql',
      'supabase/tests/w5b_asset_vertical.sql',
    ])

    phase('concurrency and adversarial scripts')
    runLocalNodeScript(w3cConcurrencyScript)
    runLocalNodeScript(w3dConcurrencyScript)
    runLocalNodeScript(w3dRunnerTestScript)
    runLocalNodeScript(w3eAdversarialTestScript)
    runLocalNodeScript(w4aConcurrencyScript)
    runLocalNodeScript(w4bConcurrencyScript)
    runLocalNodeScript(w4cConcurrencyScript)
    runLocalNodeScript(w4c3ConcurrencyScript)
    runLocalNodeScript(w5aConcurrencyScript)
    runLocalNodeScript(w5b2ConcurrencyScript)
    runLocalNodeScript(w5b3ConcurrencyScript)

    process.stdout.write(
      'DB_SMOKE_OK: migrations W0-W3/W4A-W4D.2.1/W5A-W5B.3 aplicadas, schema esperado presente e testes pgTAP/concurrency/runner/adversarial aprovados.\n',
    )
    break
  }
  default:
    fail(`Comando local não permitido: ${command}`)
}
