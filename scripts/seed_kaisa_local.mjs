import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

const container = process.argv[2] ?? '';
const password = process.env.KAISA_SEED_PASSWORD ?? '';
if (!/^supabase_db_[a-zA-Z0-9_-]+$/.test(container) ||
    !/^[A-Za-z0-9_-]{24,72}$/.test(password)) {
  console.error('Usage: set KAISA_SEED_PASSWORD to a random 24–72 character base64url value, then pass a local supabase_db_* container name.');
  process.exit(1);
}

// Fix the socket explicitly. A remote Docker context or Postgres URL cannot
// redirect this command to another machine.
const socket = process.platform === 'win32'
  ? 'npipe:////./pipe/docker_engine'
  : 'unix:///var/run/docker.sock';
const env = { ...process.env };
delete env.DOCKER_HOST;
delete env.DOCKER_CONTEXT;
delete env.KAISA_SEED_PASSWORD;
const sql = readFileSync(new URL('./seed_kaisa_local.sql', import.meta.url), 'utf8')
  .replace(/^\uFEFF/, '');
const result = spawnSync('docker', [
  '--host', socket, 'exec', '-i', container,
  'psql', '-X', '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'postgres',
], { env, input: "\\set kaisa_seed_password " + password + '\n' + sql, encoding: 'utf8' });
if (result.error || result.status !== 0) {
  // PostgreSQL errors can include the failing SQL. Keep seed credentials out
  // of application and terminal logs.
  console.error('Local seed failed. Check that the named Supabase container is running and the KAISA schema is installed.');
  process.exit(1);
}
console.log(result.stdout.trim());
