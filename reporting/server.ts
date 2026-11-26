import { createServer, type IncomingMessage, type ServerResponse } from 'node:http';
import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { DatabaseSync } from 'node:sqlite';

const HOST = '127.0.0.1';
const PORT = 8787;
export function historyPath(home: string, environment: NodeJS.ProcessEnv): string {
  const configured = environment.MAC_UNPLUGGED_DB || environment.BATTERY_SESSION_DB;
  if (configured) return configured;

  const support = join(home, 'Library', 'Application Support');
  const current = join(support, 'mac-unplugged', 'history.sqlite');
  const legacy = join(support, 'Battery Session', 'history.sqlite');
  if (existsSync(current)) return current;
  return existsSync(legacy) ? legacy : current;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type SessionRow = { id: string; started_at: number; ended_at: number | null };
type SampleRow = { recorded_at: number; charge: number; watts: number | null };
type Metrics = {
  id: string;
  durationSeconds: number;
  chargeLost: number;
  averageDischargeWatts: number | null;
};

function send(res: ServerResponse, status: number, body: { error: string } | Record<string, unknown>): void {
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
  res.end(JSON.stringify(body));
}

function finite(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value);
}

export function compare(db: DatabaseSync, id: string): Metrics | null {
  const session = db.prepare(
    'SELECT id, started_at, ended_at FROM sessions WHERE id = ? AND ended_at IS NOT NULL'
  ).get(id) as SessionRow | undefined;
  if (!session) return null;

  if (!finite(session.started_at) || !finite(session.ended_at) || session.ended_at! < session.started_at) {
    throw new Error(`Invalid timestamps for session ${id}`);
  }

  const samples = db.prepare(
    'SELECT recorded_at, charge, watts FROM samples WHERE session_id = ? ORDER BY recorded_at ASC, id ASC'
  ).all(id) as SampleRow[];
  if (samples.length < 1 || !finite(samples[0].charge) || !finite(samples.at(-1)!.charge)) {
    throw new Error(`Missing or invalid charge samples for session ${id}`);
  }

  let area = 0;
  let measuredSeconds = 0;
  for (let i = 1; i < samples.length; i++) {
    const prev = samples[i - 1];
    const curr = samples[i];
    const gap = curr.recorded_at - prev.recorded_at;
    if (!finite(gap) || gap <= 0 || gap > 90 || !finite(prev.watts) || !finite(curr.watts)) continue;
    area += (Math.max(0, -prev.watts) + Math.max(0, -curr.watts)) / 2 * gap;
    measuredSeconds += gap;
  }

  return {
    id: session.id,
    durationSeconds: session.ended_at! - session.started_at,
    chargeLost: samples[0].charge - samples.at(-1)!.charge,
    averageDischargeWatts: measuredSeconds > 0 ? area / measuredSeconds : null,
  };
}

function handle(db: DatabaseSync, req: IncomingMessage, res: ServerResponse): void {
  if (req.headers.host !== `${HOST}:${PORT}`) {
    send(res, 400, { error: 'Unexpected Host header' });
    return;
  }
  if (req.headers.origin !== undefined) {
    send(res, 403, { error: 'Origin header is not allowed' });
    return;
  }
  if (req.method !== 'GET') {
    res.setHeader('allow', 'GET');
    send(res, 405, { error: 'Method not allowed' });
    return;
  }

  let url: URL;
  try { url = new URL(req.url ?? '/', `http://${HOST}:${PORT}`); }
  catch { send(res, 400, { error: 'Invalid request URL' }); return; }
  if (url.pathname !== '/v1/compare') {
    send(res, 404, { error: 'Not found' });
    return;
  }
  const left = url.searchParams.getAll('left');
  const right = url.searchParams.getAll('right');
  if (left.length !== 1 || right.length !== 1 || !UUID.test(left[0]) || !UUID.test(right[0]) || left[0].toLowerCase() === right[0].toLowerCase()) {
    send(res, 400, { error: 'Provide distinct left and right UUIDs' });
    return;
  }
  try {
    const leftMetrics = compare(db, left[0].toLowerCase());
    const rightMetrics = compare(db, right[0].toLowerCase());
    if (!leftMetrics || !rightMetrics) {
      send(res, 404, { error: 'Session not found' });
      return;
    }
    send(res, 200, { left: leftMetrics, right: rightMetrics });
  } catch (error) {
    console.error('Comparison failed:', error);
    send(res, 500, { error: 'Could not read session data' });
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const dbPath = historyPath(homedir(), process.env);
  let db: DatabaseSync;
  try {
    db = new DatabaseSync(dbPath, { readOnly: true, timeout: 2000 });
    const version = db.prepare('PRAGMA user_version').get() as { user_version: number };
    if (version.user_version !== 1) throw new Error(`Unsupported database user_version: ${version.user_version}`);
  } catch (error) {
    console.error(`Unable to open supported read-only database at ${dbPath}:`, error);
    process.exit(1);
  }

  const server = createServer((req, res) => handle(db, req, res));
  server.on('clientError', (_error, socket) => socket.end('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n'));
  server.listen(PORT, HOST, () => console.log(`mac-unplugged comparison API listening on http://${HOST}:${PORT}`));

  function close(): void {
    server.close(() => { db.close(); process.exit(0); });
  }
  process.on('SIGINT', close);
  process.on('SIGTERM', close);
}
