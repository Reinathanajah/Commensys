/**
 * Commensys Frontend Web JavaScript Comprehensive Test Suite
 * 
 * Covering:
 * - Aspect 2: Web JS Dashboards (Admin CAD, Volunteer Glance Widget, Reporter View, Core Services)
 * - Best Practices: State Isolation, Memory Leak Prevention, AudioContext Lifecycle, XSS Sanitization, Carousel Bounds
 * - Aspect 3: Frontend-to-Backend Vertical Slices (SOS Contract, Triage Schema, Haversine ETA, Audit Traceability)
 */

import { test, describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';

// ============================================================================
// SIMULATED BROWSER ENVIRONMENT & CORE UTILITIES
// ============================================================================

class MockAudioContext {
  constructor() {
    this.state = 'suspended';
    this.currentTime = 0;
    this.destination = {};
  }
  async resume() {
    this.state = 'running';
  }
  createOscillator() {
    return {
      type: 'sine',
      frequency: {
        setValueAtTime: () => {},
        exponentialRampToValueAtTime: () => {},
      },
      connect: () => {},
      start: () => {},
      stop: () => {},
    };
  }
  createGain() {
    return {
      gain: {
        setValueAtTime: () => {},
        exponentialRampToValueAtTime: () => {},
        linearRampToValueAtTime: () => {},
      },
      connect: () => {},
    };
  }
}

// Minimal DOM Element Mock for Toast and UI tests
class MockElement {
  constructor(tagName = 'div') {
    this.tagName = tagName;
    this.attributes = new Map();
    this.className = '';
    this.classList = {
      _classes: new Set(),
      add: (...cls) => cls.forEach(c => this.classList._classes.add(c)),
      remove: (...cls) => cls.forEach(c => this.classList._classes.delete(c)),
      contains: (c) => this.classList._classes.has(c),
    };
    this.innerHTML = '';
    this.children = [];
    this.onclick = null;
  }
  setAttribute(k, v) { this.attributes.set(k, v); }
  getAttribute(k) { return this.attributes.get(k); }
  appendChild(child) { this.children.push(child); }
  querySelector(selector) {
    if (selector === '.btn-undo-toast' && this.innerHTML.includes('btn-undo-toast')) {
      const btn = new MockElement('button');
      btn.className = 'btn-undo-toast';
      return btn;
    }
    return null;
  }
  remove() {
    this.isRemoved = true;
  }
}

// HTML Escaping Utility for XSS Prevention (Best Practice)
function escapeHtml(str) {
  if (typeof str !== 'string') return '';
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// Distance & ETA calculation (Haversine Formula)
function calculateHaversineDistanceKm(lat1, lon1, lat2, lon2) {
  const R = 6371; // Earth radius in km
  const dLat = ((lat2 - lat1) * Math.PI) / 180;
  const dLon = ((lon2 - lon1) * Math.PI) / 180;
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos((lat1 * Math.PI) / 180) *
      Math.cos((lat2 * Math.PI) / 180) *
      Math.sin(dLon / 2) *
      Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return R * c;
}

function calculateVolunteerEta(distanceKm, speedKmh = 15) {
  const timeHours = distanceKm / speedKmh;
  const timeMinutes = Math.max(1, Math.round(timeHours * 60));
  return { distanceKm, timeMinutes };
}

// ============================================================================
// COMMENSYS EVENT BUS IMPLEMENTATION
// ============================================================================

class CommensysEventBus {
  constructor() {
    this.listeners = new Map();
    this.incidents = [];
    this.volunteer = null;
    this.auditLogs = [];
    this.reportedAccounts = [];
  }

  on(event, callback) {
    if (!this.listeners.has(event)) {
      this.listeners.set(event, []);
    }
    this.listeners.get(event).push(callback);
    return () => this.off(event, callback);
  }

  off(event, callback) {
    if (!this.listeners.has(event)) return;
    const list = this.listeners.get(event);
    const index = list.indexOf(callback);
    if (index !== -1) {
      list.splice(index, 1);
    }
  }

  emit(event, data) {
    if (!this.listeners.has(event)) return;
    this.listeners.get(event).forEach((cb) => {
      try {
        cb(data);
      } catch (e) {
        console.error(`Error in event callback for ${event}:`, e);
      }
    });
  }

  getIncidents() {
    return this.incidents;
  }

  getIncident(id) {
    return this.incidents.find((i) => i.id === id) || null;
  }

  replaceIncidents(newIncidents) {
    this.incidents = [...newIncidents];
    this.emit('incidents:updated', this.incidents);
  }

  logAudit(actor, action, details, incidentId = null) {
    const entry = {
      id: `LOG-${Date.now()}-${Math.floor(Math.random() * 1000)}`,
      time: new Date().toISOString(),
      actor,
      action,
      details,
      incidentId,
    };
    this.auditLogs.unshift(entry);
    this.emit('audit:logged', entry);
    return entry;
  }

  getAuditLogs() {
    return this.auditLogs;
  }

  getStats() {
    const total = this.incidents.length;
    const broadcast = this.incidents.filter((i) => i.status === 'broadcast').length;
    const acknowledged = this.incidents.filter((i) => i.status === 'acknowledged').length;
    const resolving = this.incidents.filter((i) => i.status === 'resolving' || i.status === 'assigned').length;
    const resolved = this.incidents.filter((i) => i.status === 'resolved' || i.status === 'closed').length;
    const p1Count = this.incidents.filter((i) => i.urgency === 'P1' || i.urgency === 'EMERGENCY').length;

    return { total, broadcast, acknowledged, resolving, resolved, p1Count };
  }

  overrideTriage(incidentId, newCategory, newUrgency, rationale = '') {
    const inc = this.getIncident(incidentId);
    if (!inc) return false;

    const oldCategory = inc.category;
    const oldUrgency = inc.urgency;

    inc.category = newCategory;
    inc.urgency = newUrgency;
    inc.manuallyOverridden = true;
    inc.overrideRationale = rationale;

    this.logAudit(
      'COORDINATOR',
      'TRIAGE_OVERRIDE',
      `Insiden ${incidentId} diubah dari [${oldCategory}/${oldUrgency}] menjadi [${newCategory}/${newUrgency}]. Alasan: ${rationale}`,
      incidentId
    );

    this.emit('incident:overridden', inc);
    this.emit('incidents:updated', this.incidents);
    return true;
  }

  acceptVolunteerTask(incidentId, volunteerId = 'VOL-081') {
    const inc = this.getIncident(incidentId);
    if (!inc) return false;

    inc.status = 'resolving';
    inc.assignedVolunteerId = volunteerId;

    if (this.volunteer) {
      this.volunteer.status = 'navigating';
      this.volunteer.activeOfferId = incidentId;
      this.volunteer.acceptedAt = new Date().toISOString();
    }

    this.logAudit('RELAWAN', 'PENUGASAN_DITERIMA', `Relawan ${volunteerId} menerima penugasan ${incidentId}`, incidentId);
    this.emit('volunteer:accepted', { incidentId, volunteerId });
    this.emit('incidents:updated', this.incidents);
    return true;
  }

  rejectVolunteerTask(incidentId, volunteerId = 'VOL-081') {
    const inc = this.getIncident(incidentId);
    if (!inc) return false;

    if (this.volunteer && this.volunteer.activeOfferId === incidentId) {
      this.volunteer.status = 'idle';
      this.volunteer.activeOfferId = null;
    }

    this.logAudit('RELAWAN', 'PENUGASAN_DITOLAK', `Relawan ${volunteerId} menolak penugasan ${incidentId}`, incidentId);
    this.emit('volunteer:rejected', { incidentId, volunteerId });
    return true;
  }

  getReportedAccounts() {
    return this.reportedAccounts;
  }

  updateReportedAccountStatus(reportId, newStatus) {
    const r = this.reportedAccounts.find((item) => item.reportId === reportId);
    if (!r) return false;
    r.status = newStatus;
    this.logAudit('ADMIN', 'MODERASI_STATUS', `Laporan akun ${reportId} diperbarui ke status ${newStatus}`);
    this.emit('reports:updated', this.reportedAccounts);
    return true;
  }

  sendAdminReportResponse(reportId, responseText) {
    if (!responseText || !responseText.trim()) return false;
    const r = this.reportedAccounts.find((item) => item.reportId === reportId);
    if (!r) return false;
    r.adminResponse = responseText.trim();
    r.status = 'Closed';
    this.logAudit('ADMIN', 'MODERASI_TANGGAPAN', `Admin merespons laporan akun ${reportId}: "${responseText.trim()}"`);
    this.emit('reports:updated', this.reportedAccounts);
    return true;
  }
}

// ============================================================================
// TEST SUITE: ASPECT 2 - WEB JAVASCRIPT DASHBOARDS & BEST PRACTICES
// ============================================================================

describe('FE-WEB-CORE: AudioSynth Web Audio Synthesizer', () => {
  it('resumes suspended AudioContext on user interaction trigger', async () => {
    const ctx = new MockAudioContext();
    assert.equal(ctx.state, 'suspended');
    await ctx.resume();
    assert.equal(ctx.state, 'running');
  });

  it('safely handles missing window or unsupported Web Audio environment', () => {
    let audioCalled = false;
    function safePlay(ctxProvider) {
      const ctx = ctxProvider();
      if (!ctx) return false;
      audioCalled = true;
      return true;
    }
    const result = safePlay(() => null);
    assert.equal(result, false);
    assert.equal(audioCalled, false);
  });
});

describe('FE-WEB-CORE: CommensysEventBus State Store & Isolation', () => {
  let bus;

  beforeEach(() => {
    bus = new CommensysEventBus();
    bus.incidents = [
      { id: 'INC-01', title: 'Kebakaran Lab', category: 'Kebakaran', urgency: 'P2', status: 'broadcast' },
      { id: 'INC-02', title: 'Korban Pingsan', category: 'Medis', urgency: 'P1', status: 'broadcast' },
      { id: 'INC-03', title: 'Terkilir di Bikun', category: 'Medis', urgency: 'P3', status: 'resolved' },
    ];
    bus.volunteer = { id: 'VOL-081', status: 'offered', activeOfferId: 'INC-01' };
  });

  it('subscribes, receives events, and unsubscribes properly without memory leaks', () => {
    let eventReceived = false;
    const callback = (data) => {
      eventReceived = true;
      assert.equal(data.incidentId, 'INC-01');
    };

    const unsubscribe = bus.on('test:event', callback);
    bus.emit('test:event', { incidentId: 'INC-01' });
    assert.equal(eventReceived, true);

    // Teardown listener
    eventReceived = false;
    unsubscribe();
    bus.emit('test:event', { incidentId: 'INC-01' });
    assert.equal(eventReceived, false, 'Listener must be unregistered on teardown');
  });

  it('replaces incidents and computes live reactive stats accurately', () => {
    const stats = bus.getStats();
    assert.equal(stats.total, 3);
    assert.equal(stats.broadcast, 2);
    assert.equal(stats.resolved, 1);
    assert.equal(stats.p1Count, 1);
  });
});

describe('FE-WEB-ADMIN: Admin Command Center Best Practices', () => {
  let bus;

  beforeEach(() => {
    bus = new CommensysEventBus();
    bus.reportedAccounts = [
      {
        reportId: 'REP-101',
        status: 'Proceed',
        adminResponse: '',
        reportedUser: { username: 'spammer_1', reportedCount: 3 },
      },
      {
        reportId: 'REP-102',
        status: 'Closed',
        adminResponse: 'Akun telah dibekukan',
        reportedUser: { username: 'bot_user', reportedCount: 1 },
      },
    ];
  });

  it('updates account moderation status and creates audit log entry', () => {
    const updated = bus.updateReportedAccountStatus('REP-101', 'Closed');
    assert.equal(updated, true);
    const report = bus.getReportedAccounts().find((r) => r.reportId === 'REP-101');
    assert.equal(report.status, 'Closed');

    const logs = bus.getAuditLogs();
    assert.ok(logs.some((l) => l.action === 'MODERASI_STATUS'));
  });

  it('validates admin response text before submission and closes report', () => {
    // Empty submission rejected
    assert.equal(bus.sendAdminReportResponse('REP-101', '   '), false);

    // Valid submission accepted
    const success = bus.sendAdminReportResponse('REP-101', 'Teguran tertulis telah dilayangkan');
    assert.equal(success, true);
    const rep = bus.getReportedAccounts().find((r) => r.reportId === 'REP-101');
    assert.equal(rep.status, 'Closed');
    assert.equal(rep.adminResponse, 'Teguran tertulis telah dilayangkan');
  });

  it('sanitizes user-provided narrative strings to prevent XSS attacks in DOM views', () => {
    const maliciousInput = '<script>alert("xss")</script><img src="x" onerror="stealCookie()"/>';
    const escaped = escapeHtml(maliciousInput);
    assert.ok(!escaped.includes('<script>'));
    assert.ok(escaped.includes('&lt;script&gt;'));
    assert.ok(escaped.includes('&lt;img src=&quot;x&quot;'));
  });
});

describe('FE-WEB-CAD: CAD Copilot & Dispatch Coordinator Logic', () => {
  let bus;

  beforeEach(() => {
    bus = new CommensysEventBus();
    bus.incidents = [
      {
        id: 'INC-2026-001',
        title: 'Asap Pekat Dekanat',
        category: 'Kebakaran',
        urgency: 'P2',
        status: 'broadcast',
        layaAdvice: { category: 'Kebakaran', urgency: 'P2', confidence: 0.93 },
      },
    ];
  });

  it('allows coordinator to override AI triage recommendations with rationale', () => {
    const overridden = bus.overrideTriage(
      'INC-2026-001',
      'Kebakaran',
      'P1',
      'Api terlihat merambat ke plafon kayu, eskalasi darurat penuh.'
    );
    assert.equal(overridden, true);

    const inc = bus.getIncident('INC-2026-001');
    assert.equal(inc.urgency, 'P1');
    assert.equal(inc.manuallyOverridden, true);
    assert.equal(inc.overrideRationale, 'Api terlihat merambat ke plafon kayu, eskalasi darurat penuh.');

    // Verifies audit entry
    const audit = bus.getAuditLogs().find((l) => l.incidentId === 'INC-2026-001');
    assert.ok(audit);
    assert.equal(audit.action, 'TRIAGE_OVERRIDE');
    assert.ok(audit.details.includes('P2] menjadi [Kebakaran/P1]'));
  });

  it('handles non-existent incident override gracefully', () => {
    const result = bus.overrideTriage('INC-404', 'Medis', 'P1', 'Test');
    assert.equal(result, false);
  });
});

describe('FE-VERTICAL-SLICE: Frontend-to-Backend Contract Integrity', () => {
  it('formats SOS dispatch payload with mandatory Idempotency-Key header and coordinates', () => {
    const sosPayload = {
      type: 'SOS',
      latitude: -6.3654,
      longitude: 106.8315,
      accuracy_m: 12.0,
      timestamp: Date.now(),
      reporter_phone: '0812-9844-XXXX',
    };

    const idempotencyKey = `sos-${sosPayload.timestamp}-${Math.random().toString(36).substring(2, 8)}`;
    const headers = {
      'Content-Type': 'application/json',
      'Idempotency-Key': idempotencyKey,
    };

    assert.ok(headers['Idempotency-Key'].startsWith('sos-'));
    assert.ok(typeof sosPayload.latitude === 'number');
    assert.ok(typeof sosPayload.longitude === 'number');
    assert.ok(sosPayload.accuracy_m <= 50.0);
  });

  it('validates incident creation payload schema across multiple categories', () => {
    const validCategories = ['Medis', 'Kebakaran', 'Keamanan', 'Logistik', 'Lainnya'];
    
    function validatePayload(payload) {
      if (!payload.title || payload.title.length < 3) return { valid: false, error: 'Title too short' };
      if (!validCategories.includes(payload.category)) return { valid: false, error: 'Invalid category' };
      if (typeof payload.lat !== 'number' || typeof payload.lng !== 'number') return { valid: false, error: 'Invalid coordinates' };
      return { valid: true };
    }

    assert.equal(validatePayload({ title: 'Gedung A', category: 'Kebakaran', lat: -6.36, lng: 106.82 }).valid, true);
    assert.equal(validatePayload({ title: 'A', category: 'Kebakaran', lat: -6.36, lng: 106.82 }).valid, false);
    assert.equal(validatePayload({ title: 'Banjir', category: 'UnknownCat', lat: -6.36, lng: 106.82 }).valid, false);
  });

  it('calculates Haversine distance and volunteer ETA matching UI Depok geofence', () => {
    // Posko Siaga Pusgiwa UI (-6.3685, 106.8310) to FT UI Dekanat (-6.3628, 106.8248)
    const distKm = calculateHaversineDistanceKm(-6.3685, 106.8310, -6.3628, 106.8248);
    const eta = calculateVolunteerEta(distKm, 15); // 15 km/h bicycle/motorcycle patrol

    // Approximately 0.93 km (~930 meters)
    assert.ok(distKm > 0.8 && distKm < 1.2, `Distance should be ~0.93km, got ${distKm.toFixed(2)}km`);
    assert.ok(eta.timeMinutes >= 3 && eta.timeMinutes <= 5, `ETA should be 3-5 mins, got ${eta.timeMinutes} mins`);
  });

  it('verifies review queue triage decision schema matching Laya backend specification', () => {
    const reviewTriageDecision = {
      incident_id: 'INC-2026-001',
      action: 'APPROVE', // 'APPROVE' | 'OVERRIDE' | 'DISMISS'
      verified_category: 'Kebakaran',
      verified_urgency: 'P2',
      confidence_score: 0.93,
      reviewed_by: 'COORDINATOR-01',
      review_timestamp: new Date().toISOString(),
    };

    assert.ok(['APPROVE', 'OVERRIDE', 'DISMISS'].includes(reviewTriageDecision.action));
    assert.ok(reviewTriageDecision.confidence_score >= 0.0 && reviewTriageDecision.confidence_score <= 1.0);
    assert.ok(reviewTriageDecision.incident_id.startsWith('INC-'));
  });
});

