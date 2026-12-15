import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { once } from 'node:events';

const NODE = process.env.NODE24_BIN ?? process.execPath;
const LEFT = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const RIGHT = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

test('renamed database keeps existing history and overrides', async (t) => {
  const home = await mkdtemp(join(tmpdir(), 'mac-unplugged-history-'));
  t.after(() => rm(home, { recursive: true, force: true }));
  const { historyPath } = await import('./server.ts');
  const current = join(home, 'Library', 'Application Support', 'mac-unplugged', 'history.sqlite');
  const legacy = join(home, 'Library', 'Application Support', 'Battery Session', 'history.sqlite');
  assert.equal(historyPath(home, {}), current);
  await mkdir(dirname(legacy), { recursive: true });
  await writeFile(legacy, '');
  assert.equal(historyPath(home, {}), legacy);
  await mkdir(dirname(current), { recursive: true });
  await writeFile(current, '');
  assert.equal(historyPath(home, {}), current);
  assert.equal(historyPath(home, { MAC_UNPLUGGED_DB: legacy, BATTERY_SESSION_DB: current }), legacy);
  assert.equal(historyPath(home, { BATTERY_SESSION_DB: legacy }), legacy);
});

test('read-only compare API computes metrics from a fixture database', async (t) => {
  const dir = await mkdtemp(join(tmpdir(), 'battery-reporting-'));
  const dbPath = join(dir, 'fixture.sqlite');
  const { DatabaseSync } = await import('node:sqlite');
  const db = new DatabaseSync(dbPath);
  db.exec(`PRAGMA user_version=1;
    CREATE TABLE sessions (id TEXT PRIMARY KEY, started_at REAL NOT NULL, ended_at REAL);
    CREATE TABLE samples (id INTEGER PRIMARY KEY, session_id TEXT, recorded_at REAL NOT NULL, charge REAL NOT NULL, watts REAL, external INTEGER, charging INTEGER, minutes INTEGER, cycles INTEGER, capacity_mah INTEGER, temperature_c REAL);`);
  const add = db.prepare('INSERT INTO sessions VALUES (?, ?, ?)');
  add.run(LEFT, 1000, 1120);
  add.run(RIGHT, 2000, 2180);
  const sample = db.prepare('INSERT INTO samples (session_id, recorded_at, charge, watts) VALUES (?, ?, ?, ?)');
  sample.run(LEFT, 1000, 90, -10);
  sample.run(LEFT, 1060, 85, -20);
  sample.run(LEFT, 1120, 80, 5);
  sample.run(RIGHT, 2000, 75, null);
  sample.run(RIGHT, 2060, 70, -8);
  sample.run(RIGHT, 2180, 65, -8); // 120 second gap is excluded
  // The additive v1 extension is outside the discharge API, even for a valid UUID.
  db.exec(`CREATE TABLE connected_sessions(id TEXT PRIMARY KEY, started_at REAL NOT NULL, ended_at REAL);
    CREATE TABLE connected_samples(id INTEGER PRIMARY KEY, session_id TEXT, recorded_at REAL, charge REAL, watts REAL, charging INTEGER);
    INSERT INTO connected_sessions VALUES ('cccccccc-cccc-4ccc-8ccc-cccccccccccc', 1300, 1360);
    INSERT INTO connected_samples VALUES (1, 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', 1300, 50, 12, 1),
      (2, 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', 1360, 51, 0, NULL);`);
  db.close();

  t.after(() => rm(dir, { recursive: true, force: true }));
  const { compare } = await import('./server.ts');
  const readDb = new DatabaseSync(dbPath, { readOnly: true });
  t.after(() => readDb.close());
  assert.deepEqual(compare(readDb, LEFT), {
    id: LEFT, durationSeconds: 120, chargeLost: 10, averageDischargeWatts: 12.5,
  });
  assert.deepEqual(compare(readDb, RIGHT), {
    id: RIGHT, durationSeconds: 180, chargeLost: 10, averageDischargeWatts: null,
  });
  assert.equal(compare(readDb, 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'), null);

  if (process.env.BATTERY_HTTP_TEST === '1') {
    const child = spawn(NODE, [new URL('./server.ts', import.meta.url).pathname], {
      env: { ...process.env, MAC_UNPLUGGED_DB: dbPath }, stdio: ['ignore', 'pipe', 'inherit'],
    });
    t.after(() => child.kill());
    await Promise.race([
      once(child.stdout, 'data'),
      once(child, 'exit').then(([code]) => { throw new Error(`Reporting server exited: ${code}`); }),
    ]);
    const url = new URL('http://127.0.0.1:8787/v1/compare');
    url.search = new URLSearchParams({ left: LEFT, right: RIGHT });
    const good = await fetch(url);
    assert.equal(good.status, 200);
    assert.deepEqual(await good.json(), { left: compare(readDb, LEFT), right: compare(readDb, RIGHT) });
    assert.equal((await fetch(url, { headers: { Origin: 'https://example.com' } })).status, 403);
    assert.equal((await fetch(url, { method: 'POST' })).status, 405);
    url.searchParams.set('right', 'cccccccc-cccc-4ccc-8ccc-cccccccccccc');
    assert.equal((await fetch(url)).status, 404);
    url.searchParams.set('right', LEFT);
    assert.equal((await fetch(url)).status, 400);
  }
});

test('refuses databases with a different schema version', async (t) => {
  const dir = await mkdtemp(join(tmpdir(), 'battery-reporting-version-'));
  const dbPath = join(dir, 'fixture.sqlite');
  const { DatabaseSync } = await import('node:sqlite');
  const db = new DatabaseSync(dbPath);
  db.exec('PRAGMA user_version=2');
  db.close();
  const child = spawn(NODE, ['--experimental-strip-types', new URL('./server.ts', import.meta.url).pathname], {
    env: { ...process.env, MAC_UNPLUGGED_DB: dbPath },
    stdio: 'ignore',
  });
  t.after(() => rm(dir, { recursive: true, force: true }));
  const [code] = await once(child, 'exit');
  assert.equal(code, 1);
});
