// Shared k6 configuration, anti-production target guard, and SLO stage profiles (< 90 LOC).
import { check } from 'k6';

export const BASE_URL = String(__ENV.K6_BASE_URL || 'http://127.0.0.1:8000').replace(/\/$/, '');
export const LOAD_PROFILE = String(__ENV.LOAD_PROFILE || 'ci').toLowerCase();

const ALLOWED_LOCAL_HOSTS = new Set([
  '127.0.0.1',
  'localhost',
  '[::1]',
  '::1',
  'host.docker.internal',
  'api',
  'backend',
  'commensys-api',
]);

export function assertSafeLoadTarget(rawUrl = BASE_URL) {
  const match = /^https?:\/\/([^/:?#]+)/i.exec(rawUrl);
  const host = (match ? match[1] : '').toLowerCase();
  if (!ALLOWED_LOCAL_HOSTS.has(host) || host.includes('commensys.my.id')) {
    throw new Error(`Refusing k6 load test against non-isolated host '${host}' (${rawUrl}).`);
  }
}

export function resolveStages() {
  if (LOAD_PROFILE === 'soak') {
    return [
      { duration: '1m', target: 25 },
      { duration: '15m', target: 25 },
      { duration: '30s', target: 0 },
    ];
  }
  if (LOAD_PROFILE === 'full') {
    return [
      { duration: '30s', target: 30 },
      { duration: '2m', target: 120 },
      { duration: '30s', target: 0 },
    ];
  }
  return [
    { duration: '10s', target: 10 },
    { duration: '20s', target: 25 },
    { duration: '5s', target: 0 },
  ];
}

export const SHARED_THRESHOLDS = {
  http_req_failed: ['rate<0.01'],
  'http_req_duration{endpoint:health}': ['p(99)<100'],
  'http_req_duration{endpoint:incidents}': ['p(95)<250'],
  'http_req_duration{endpoint:incidents_304}': ['p(95)<60'],
};

export function authHeaders(token, extra = {}) {
  return {
    'Content-Type': 'application/json',
    ...(token ? { Authorization: `Bearer ${token}` } : {}),
    ...extra,
  };
}

export function assertStatus(res, expected, label) {
  return check(res, {
    [`${label} status ${expected}`]: (r) => Array.isArray(expected) ? expected.includes(r.status) : r.status === expected,
  });
}
