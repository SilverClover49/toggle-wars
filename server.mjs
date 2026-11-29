import http from 'node:http';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { Flagsmith } from '@flagsmith/nodejs';

const root = path.dirname(fileURLToPath(import.meta.url));
const environmentKey = process.env.FLAGSMITH_ENVIRONMENT_KEY;
const apiUrl = process.env.FLAGSMITH_API_URL || 'http://localhost:8000/api/v1/';
const eventsApiUrl = process.env.FLAGSMITH_EVENTS_URL || 'http://localhost:8000/api/';

if (!environmentKey) {
  throw new Error('FLAGSMITH_ENVIRONMENT_KEY is required');
}

const flagsmith = new Flagsmith({
  environmentKey,
  enableEvents: true,
  apiUrl,
  eventProcessorConfig: { eventsApiUrl }
});

const allowedEvents = new Set(['subscription_retained_30d', 'support_contact']);
const exposures = new Map();
const MAX_BODY = 64 * 1024;

const send = (res, status, body) => {
  if (res.headersSent) return;
  let payload;
  try {
    payload = JSON.stringify(body);
  } catch {
    status = 500;
    payload = '{"error":"unserializable response"}';
  }
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8' });
  res.end(payload);
};

const readBody = (req) => new Promise((resolve, reject) => {
  let data = '';
  req.setEncoding('utf8');
  req.on('data', (chunk) => {
    data += chunk;
    if (data.length > MAX_BODY) {
      reject(new Error('body too large'));
      req.destroy();
    }
  });
  req.on('end', () => {
    try {
      resolve(JSON.parse(data || '{}'));
    } catch (error) {
      reject(error);
    }
  });
  req.on('error', reject);
});

const withTimeout = (promise, ms, fallback) => Promise.race([
  promise,
  new Promise((resolve) => setTimeout(() => resolve(fallback), ms))
]);

const server = http.createServer(async (req, res) => {
  try {
    const url = new URL(req.url, 'http://localhost');

    if (req.method === 'GET' && url.pathname === '/') {
      const html = await readFile(path.join(root, 'public', 'index.html'), 'utf8');
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
      res.end(html);
      return;
    }

    if (req.method === 'GET' && url.pathname === '/api/variant') {
      const identity = url.searchParams.get('identity') || `visitor-${randomUUID()}`;
      if (exposures.has(identity)) {
        send(res, 200, { identity, variant: exposures.get(identity), inExperiment: true, cached: true });
        return;
      }
      const flag = await withTimeout(
        flagsmith.getExperimentFlag('cancel_flow_save_offer', identity),
        2000,
        { value: 'control', experiment: null }
      );
      exposures.set(identity, flag.value);
      send(res, 200, { identity, variant: flag.value, inExperiment: Boolean(flag.experiment?.inExperiment) });
      return;
    }

    if (req.method === 'POST' && url.pathname === '/api/event') {
      const body = await readBody(req);
      const { identity, event, value } = body;
      if (typeof identity !== 'string' || !identity || typeof event !== 'string' || !event) {
        send(res, 400, { error: 'identity and event must be non-empty strings' });
        return;
      }
      if (!allowedEvents.has(event)) {
        send(res, 400, { error: 'unknown event' });
        return;
      }
      const numericValue = typeof value === 'number' && Number.isFinite(value) ? value : 1;
      flagsmith.trackEvent(event, { identifier: identity, value: numericValue });
      send(res, 200, { ok: true, identity, event, value: numericValue });
      return;
    }

    send(res, 404, { error: 'not found' });
  } catch (error) {
    send(res, error.message === 'body too large' ? 413 : error instanceof SyntaxError ? 400 : 500, { error: error.message });
  }
});

process.on('uncaughtException', (error) => {
  console.error('uncaught exception:', error.message);
});

server.listen(3000, () => {
  console.log('Streakly running at http://localhost:3000');
});

const shutdown = async () => {
  try {
    await Promise.race([flagsmith.close(), new Promise((resolve) => setTimeout(resolve, 2000))]);
  } catch {}
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 1000).unref();
};

process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
