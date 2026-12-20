import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

assert.ok(process.argv[2], 'Usage: node core-smoke.mjs <path to hc or herdr-core.exe>');
const hc = resolve(process.argv[2]);
const root = mkdtempSync(join(tmpdir(), 'communicate-core-'));
const env = {
  ...process.env,
  HC_SESSION: 'poc-' + randomUUID().slice(0, 12),
  XDG_STATE_HOME: join(root, 'state'),
  XDG_CONFIG_HOME: join(root, 'config'),
  XDG_RUNTIME_DIR: join(root, 'runtime'),
};
for (const name of ['HC_TERMINAL_ID', 'HC_SOCKET', 'HC_ADDRESS']) delete env[name];
mkdirSync(env.XDG_RUNTIME_DIR);
const config = join(env.XDG_CONFIG_HOME, 'herdr-core');
mkdirSync(config, { recursive: true });
writeFileSync(join(config, 'config.toml'), 'notes = false\n');
const fixture = join(root, 'fixture.cjs');
writeFileSync(fixture, `
const readline = require('node:readline');
const harness = process.argv[2];
const report = (state) => process.stdout.write('\\x1b]7501;state=' + state + ':app=' + harness + '\\x1b\\\\');
report(process.argv[3]);
const input = readline.createInterface({ input: process.stdin });
input.on('line', (line) => {
  const [operation, id, body] = line.trim().split(' ');
  if (operation === 'quit') return input.close();
  if (operation === 'busy') return report('working');
  if (operation === 'idle' || operation === 'done') return report(operation);
  report('working');
  if (operation === 'generate') console.log('RESULT ' + id + ' fixture-context-' + harness);
  if (operation === 'deliver') console.log('RECEIPT ' + id + ' ' + body);
  setTimeout(() => report('idle'), 350);
});
`);

function invoke(...args) {
  return spawnSync(hc, args, { cwd: root, env, encoding: 'utf8', timeout: 10000, windowsHide: true });
}
function call(...args) {
  const r = invoke(...args);
  assert.equal(r.status, 0, r.error?.message || r.stderr || r.stdout);
  return r.stdout.trim();
}
async function guard(pane, expected, message) {
  for (let i = 0; i < 40; i++) {
    const r = invoke('send', pane, message, '--if', expected, '--json');
    if (r.status === 0) return JSON.parse(r.stdout);
    assert.match(r.stderr + r.stdout, /status_mismatch|not (idle|working)/);
    await delay(100);
  }
  throw new Error('Timed out waiting for ' + expected + ': ' + pane);
}

const terminals = ['source', 'target'];
try {
  call('server', 'start');
  for (const [name, harness, state] of [['source', 'codex', 'idle'], ['target', 'claude', 'working']]) {
    console.log('START', call('run', '--bg', '--json', '--no-parent', '--name', name, '--', process.execPath, '--preserve-symlinks-main', fixture, harness, state));
  }
  // Sending with the working guard also establishes that core has observed that status.
  await guard('target', 'working', 'busy');
  const rejected = invoke('send', 'target', 'generate never-delivered', '--if', 'idle', '--json');
  assert.notEqual(rejected.status, 0);
  assert.match(rejected.stderr + rejected.stdout, /status_mismatch|not idle/);
  await guard('target', 'working', 'idle');
  for (const [flow, generation, delivery] of [['Ask', 'target', 'source'], ['Share', 'source', 'target']]) {
    const id = randomUUID().slice(0, 8);
    const generated = JSON.parse(call('send', generation, 'generate ' + id, '--if', 'idle', '--wait', '--timeout', '5', '--json'));
    assert.equal(generated.started, true);
    assert.equal(generated.wait.reason, 'status');
    assert.equal(generated.wait.status, 'idle');
    const lines = call('read', generation);
    const matches = [...lines.matchAll(new RegExp('^RESULT ' + id + ' (fixture-context-[a-z]+)\\s*$', 'gm'))];
    assert.equal(matches.length, 1, lines);
    const delivered = JSON.parse(call('send', delivery, 'deliver ' + id + ' ' + matches[0][1], '--if', 'idle', '--wait', '--timeout', '5', '--json'));
    assert.equal(delivered.wait.reason, 'status');
    assert.equal(delivered.wait.status, 'idle');
    assert.ok(call('read', delivery).includes('RECEIPT ' + id + ' ' + matches[0][1]));
    console.log(flow + ' fixture round trip passed');
  }
  assert.ok(!call('read', 'target').includes('RESULT never-delivered'));
  console.log('Working guard prevented the rejected input');
  await guard('target', 'idle', 'done');
  const done = invoke('send', 'target', 'generate done-probe', '--if', 'idle', '--json');
  assert.notEqual(done.status, 0);
  assert.match(done.stderr + done.stdout, /is done, not idle/);
  console.log('The raw done state also fails the exact idle guard');
} finally {
  for (const terminal of terminals) invoke('kill', terminal);
  invoke('server', 'stop');
  console.log('Isolated test files:', root);
}
