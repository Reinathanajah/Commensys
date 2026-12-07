// k6 L1/L3/L5 suite: Read/Poll baseline with ETag 304, auth burst checks, and soak stability.
import http from 'k6/http';
import { check, sleep } from 'k6';
import { assertSafeLoadTarget, authHeaders, BASE_URL, resolveStages, SHARED_THRESHOLDS } from './config.js';

assertSafeLoadTarget();

export const options = {
  stages: resolveStages(),
  thresholds: SHARED_THRESHOLDS,
};

const TEST_USER = __ENV.K6_TEST_USER || 'wahibjosh';
const TEST_PASS = __ENV.K6_TEST_PASS || 'joshwahib';

export function setup() {
  assertSafeLoadTarget();
  const res = http.post(
    `${BASE_URL}/api/auth/login`,
    JSON.stringify({ username_or_email: TEST_USER, password: TEST_PASS }),
    { headers: { 'Content-Type': 'application/json' }, tags: { endpoint: 'login' } },
  );
  check(res, { 'setup login ok': (r) => r.status === 200 });
  const body = res.json() || {};
  return { token: body.access_token || '' };
}

let cachedEtag = '';

export default function (data) {
  const token = data?.token || '';
  const roll = Math.random();

  if (roll < 0.10) {
    const h = http.get(`${BASE_URL}/health`, { tags: { endpoint: 'health' } });
    check(h, { 'health 200': (r) => r.status === 200 });
  } else if (roll < 0.70) {
    const headers = authHeaders(token, cachedEtag ? { 'If-None-Match': cachedEtag } : {});
    const tag = cachedEtag ? 'incidents_304' : 'incidents';
    const res = http.get(`${BASE_URL}/api/incidents?limit=25&offset=0`, { headers, tags: { endpoint: tag } });
    const nextEtag = res.headers.Etag || res.headers.ETag || res.headers.etag;
    if (res.status === 200 && nextEtag) cachedEtag = nextEtag;
    check(res, { 'incidents 200 or 304': (r) => r.status === 200 || r.status === 304 });
  } else if (roll < 0.90) {
    const n = http.get(`${BASE_URL}/api/notifications`, { headers: authHeaders(token), tags: { endpoint: 'notifications' } });
    check(n, { 'notifications 200': (r) => r.status === 200 });
  } else {
    const p = http.get(`${BASE_URL}/api/presence/users`, { headers: authHeaders(token), tags: { endpoint: 'presence' } });
    check(p, { 'presence 200': (r) => r.status === 200 });
  }
  sleep(0.25);
}
