// k6 L2/L4 suite: Idempotent SOS burst & WebSocket 5 km fanout coordinate-leak guard.
import http from 'k6/http';
import ws from 'k6/ws';
import { check, sleep } from 'k6';
import { assertSafeLoadTarget, authHeaders, BASE_URL } from './config.js';

assertSafeLoadTarget();

const FORBIDDEN_COORD_KEYS = new Set(['latitude', 'longitude', 'approx_latitude', 'approx_longitude']);
const TEST_USER = __ENV.K6_TEST_USER || 'wahibjosh';
const TEST_PASS = __ENV.K6_TEST_PASS || 'joshwahib';

export const options = {
  scenarios: {
    sos_idempotency: {
      executor: 'shared-iterations',
      vus: 10,
      iterations: 30,
      exec: 'runSosIdempotency',
    },
    ws_fanout: {
      executor: 'constant-vus',
      vus: Number(__ENV.K6_WS_VUS || 20),
      duration: '15s',
      exec: 'runWsSubscriber',
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.02'],
    checks: ['rate>0.99'],
  },
};

function hasForbiddenKeys(node) {
  if (!node || typeof node !== 'object') return false;
  if (Array.isArray(node)) return node.some(hasForbiddenKeys);
  return Object.entries(node).some(([k, v]) => FORBIDDEN_COORD_KEYS.has(k) || hasForbiddenKeys(v));
}

export function setup() {
  assertSafeLoadTarget();
  const res = http.post(
    `${BASE_URL}/api/auth/login`,
    JSON.stringify({ username_or_email: TEST_USER, password: TEST_PASS }),
    { headers: { 'Content-Type': 'application/json' } },
  );
  check(res, { 'k6 setup auth 200': (r) => r.status === 200 });
  return { token: res.json()?.access_token || '' };
}

export function runSosIdempotency(data) {
  const payload = JSON.stringify({
    category: 'medical',
    latitude: -6.3682,
    longitude: 106.8224,
    location_source: 'gps',
    severity: 'critical',
  });
  const res = http.post(`${BASE_URL}/api/sos`, payload, {
    headers: authHeaders(data.token, { 'Idempotency-Key': 'k6-shared-sos-idemp-key' }),
  });
  check(res, { 'idempotent sos 200 or 201': (r) => r.status === 200 || r.status === 201 });
}

export function runWsSubscriber(data) {
  const wsBase = BASE_URL.replace(/^http/i, 'ws');
  const url = `${wsBase}/ws/alerts?lat=-6.368&lng=106.822&token=${encodeURIComponent(data.token)}`;
  const res = ws.connect(url, {}, (socket) => {
    socket.on('open', () => socket.send(JSON.stringify({ type: 'ping' })));
    socket.on('message', (raw) => {
      try {
        const msg = JSON.parse(raw);
        check(msg, { 'zero leaked ws coordinates': (m) => !hasForbiddenKeys(m) });
      } catch (_) {}
    });
    socket.setTimeout(() => socket.close(), 2500);
  });
  check(res, { 'ws handshake 101': (r) => r && r.status === 101 });
  sleep(0.5);
}
