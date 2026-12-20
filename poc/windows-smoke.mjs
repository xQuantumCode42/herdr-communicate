import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

assert.equal(process.platform, 'win32');
assert.ok(process.argv[2], 'Usage: node windows-smoke.mjs <absolute path to herdr.exe>');
const herdr = resolve(process.argv[2]);
const root = mkdtempSync(join(tmpdir(), 'herdr-communicate-'));
const plugin = join(root, 'probe');
mkdirSync(plugin);
const env = {
  ...process.env,
  XDG_CONFIG_HOME: join(root, 'config'),
  XDG_STATE_HOME: join(root, 'state'),
  HERDR_CONFIG_PATH: join(root, 'config.toml'),
  HERDR_SOCKET_PATH: 'communicate-poc-' + randomUUID(),
};
for (const name of Object.keys(env)) {
  if (/^HERDR_/i.test(name) && !['HERDR_CONFIG_PATH', 'HERDR_SOCKET_PATH'].includes(name)) {
    delete env[name];
  }
}
writeFileSync(env.HERDR_CONFIG_PATH, 'onboarding = false\n[session]\nresume_agents_on_restore = false\n');
writeFileSync(join(plugin, 'herdr-plugin.toml'), `
id = "poc.communicate"
name = "Communication API Probe"
version = "0.0.1"
min_herdr_version = "0.9.5"
platforms = ["windows"]
[[actions]]
id = "context"
title = "Capture test context"
command = ["node", "--preserve-symlinks-main", "context.cjs"]
[[panes]]
id = "popup"
title = "Test popup"
placement = "popup"
command = ["node", "--preserve-symlinks-main", "context.cjs", "popup"]
`);
writeFileSync(join(plugin, 'context.cjs'), `
const fs = require('node:fs');
fs.writeFileSync(process.argv[2] || 'action', process.env.HERDR_PLUGIN_CONTEXT_JSON || '{}');
`);
writeFileSync(join(root, 'fixture.cjs'), `
const readline = require('node:readline');
const { execFileSync } = require('node:child_process');
const label = process.argv[2];
function report(state) {
  execFileSync(process.env.HERDR_BIN_PATH, [
    'pane', 'report-agent', process.env.HERDR_PANE_ID, '--source', 'poc-fixture',
    '--agent', label, '--state', state,
  ]);
}
report('idle');
readline.createInterface({ input: process.stdin }).on('line', (line) => {
  const [operation, id, content] = line.trim().split(' ');
  if (id) {
    report('working');
    if (operation === 'delivery') console.log('RECEIPT ' + id + ' ' + content);
    else console.log('RESULT ' + id + ' fixture-context-' + label);
    setTimeout(() => report('idle'), 250);
  }
});
`);

function call(...args) {
  const output = execFileSync(herdr, args, { cwd: root, env, encoding: 'utf8', timeout: 8000, stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  return output.startsWith('{') ? JSON.parse(output).result : output;
}

async function until(read, accepts, title) {
  for (let attempt = 0; attempt < 30; attempt++) {
    let value;
    try { value = read(); } catch (error) { if (attempt === 29) throw error; }
    if (accepts(value)) return value;
    await delay(150);
  }
  throw new Error('Timed out: ' + title);
}

const server = spawn(herdr, ['server'], { cwd: root, env, stdio: 'ignore', windowsHide: true });
try {
  await until(() => call('api', 'snapshot'), Boolean, 'isolated server');
  call('plugin', 'link', plugin);
  assert.equal(call('plugin', 'action', 'list', '--plugin', 'poc.communicate').actions[0].action_id, 'context');
  const { root_pane: a } = call('workspace', 'create', '--cwd', root, '--label', 'Fixture');
  call('plugin', 'action', 'invoke', 'context', '--plugin', 'poc.communicate');
  const readContext = (file) => () => {
    const path = join(plugin, file);
    return existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : undefined;
  };
  const action = await until(readContext('action'), Boolean, 'action context');
  assert.equal(action.focused_pane_id, a.pane_id);
  call('plugin', 'pane', 'open', '--plugin', 'poc.communicate', '--entrypoint', 'popup');
  const popup = await until(readContext('popup'), Boolean, 'popup context');
  assert.equal(popup.focused_pane_id, a.pane_id);
  assert.equal(call('api', 'snapshot').snapshot.focused_pane_id, a.pane_id);
  console.log('ACTION and POPUP context, unchanged server focus');

  const { pane: b } = call('pane', 'split', a.pane_id, '--direction', 'right', '--no-focus');
  const endpoints = [[a.pane_id, 'codex'], [b.pane_id, 'claude']];
  for (const [pane, label] of endpoints) {
    copyFileSync(process.execPath, join(root, label + '.exe'));
    call('pane', 'run', pane, '.\\' + label + '.exe --preserve-symlinks-main fixture.cjs ' + label);
    await until(() => call('agent', 'get', pane).agent, (agent) => agent?.agent === label && agent.agent_status === 'idle', label);
  }
  console.log('AGENTS', call('agent', 'list').agents.map(({ pane_id, agent, agent_status }) => ({ pane_id, agent, agent_status })));

  function report(pane, label, state) {
    call('pane', 'report-agent', pane, '--source', 'poc-fixture', '--agent', label, '--state', state);
  }
  function prompt(pane, text) {
    return call('agent', 'prompt', pane, text, '--wait', '--timeout', '4000');
  }
  function output(pane) {
    return JSON.stringify(call('agent', 'read', pane, '--source', 'recent-unwrapped'));
  }
  for (const [name, generation, delivery] of [['ask', endpoints[1], endpoints[0]], ['share', endpoints[0], endpoints[1]]]) {
    const id = randomUUID();
    prompt(generation[0], 'generate ' + id);
    const matches = [...output(generation[0]).matchAll(new RegExp('RESULT ' + id + ' (fixture-context-[a-z]+)', 'g'))];
    assert.equal(matches.length, 1);
    const content = matches[0][1];
    assert.equal(content, 'fixture-context-' + generation[1]);
    prompt(delivery[0], 'delivery ' + id + ' ' + content);
    assert.ok(output(delivery[0]).includes('RECEIPT ' + id + ' ' + content));
    console.log('FIXTURE ROUND TRIP', name);
  }
  report(b.pane_id, 'claude', 'blocked');
  assert.throws(() => prompt(b.pane_id, 'generate blocked-probe'), /agent_blocked/);
  report(b.pane_id, 'claude', 'working');
  assert.equal(call('agent', 'get', b.pane_id).agent.agent_status, 'working');
  prompt(b.pane_id, 'generate working-probe');
  assert.ok(output(b.pane_id).includes('RESULT working-probe fixture-context-claude'));
  console.log('PROMPT accepted while working and rejected while blocked');
  call('pane', 'report-metadata', b.pane_id, '--source', 'poc.communicate', '--token', 'communicate_mail=✉ 2');
  assert.equal(call('agent', 'get', b.pane_id).agent.tokens.communicate_mail, '✉ 2');
  call('pane', 'report-metadata', b.pane_id, '--source', 'poc.communicate', '--clear-token', 'communicate_mail');
  assert.equal(call('agent', 'get', b.pane_id).agent.tokens?.communicate_mail, undefined);
  call('plugin', 'unlink', 'poc.communicate');
  assert.equal(call('plugin', 'list', '--json').plugins.length, 0);
  console.log('METADATA set/clear and plugin unlink passed');
} finally {
  try { call('server', 'stop'); } finally { server.kill(); }
  console.log('Isolated test files:', root);
}
