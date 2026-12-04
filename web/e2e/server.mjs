// Starts an isolated stack for browser tests: Anvil :8546 -> deploy -> `next dev` :3100.
// Nothing here touches the demo stack on :8545/:3000. Playwright launches this via webServer.
import {spawn, spawnSync} from 'node:child_process';
import {existsSync, mkdirSync, readFileSync} from 'node:fs';
import {dirname, join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

const web = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const root = resolve(web, '..');
const exe = process.platform === 'win32' ? '.exe' : '';
const foundry = join(root, 'tools', 'foundry');
const anvilBin = existsSync(join(foundry, `anvil${exe}`)) ? join(foundry, `anvil${exe}`) : 'anvil';
const RPC = 'http://127.0.0.1:8546';
const envFile = join(web, '.e2e', 'env');
mkdirSync(join(web, '.e2e'), {recursive: true});

const children = [];
function killAll() {
  for (const c of children) {
    if (process.platform === 'win32') spawnSync('taskkill', ['/F', '/T', '/PID', String(c.pid)], {stdio: 'ignore'});
    else c.kill('SIGTERM');
  }
}
for (const sig of ['SIGINT', 'SIGTERM', 'SIGBREAK']) process.on(sig, () => { killAll(); process.exit(0); });
process.on('exit', killAll);

const anvil = spawn(anvilBin, ['--host', '127.0.0.1', '--port', '8546', '--chain-id', '31337', '--silent'], {stdio: 'ignore'});
children.push(anvil);
for (let i = 0; i < 80; i++) { // wait for the RPC
  try { const r = await fetch(RPC, {method: 'POST', headers: {'content-type': 'application/json'}, body: '{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}'}); if (r.ok) break; } catch {}
  await new Promise(r => setTimeout(r, 250));
}
const deploy = spawnSync('bash', ['scripts/deploy.sh'], {cwd: root, env: {...process.env, RPC_URL: RPC, ENV_OUT: envFile}, stdio: 'inherit'});
if (deploy.status !== 0) { killAll(); process.exit(1); }

const env = Object.fromEntries(readFileSync(envFile, 'utf8').split('\n').filter(Boolean).map(l => l.split('=')));
const next = spawn(process.execPath, [join(web, 'node_modules', 'next', 'dist', 'bin', 'next'), 'dev', '--hostname', '127.0.0.1', '--port', '3100'], {
  cwd: web, stdio: 'inherit', env: {...process.env, ...env, NEXT_DIST_DIR: '.next-e2e', NEXT_TELEMETRY_DISABLED: '1'},
});
children.push(next);
next.on('exit', code => { killAll(); process.exit(code ?? 1); });
