/** Commensys In-Memory Reactive Event Bus & State Store. */
class EventBusService {
  constructor() {
    this.listeners = new Map();
    this.busEventCount = 0;
    const g = typeof window !== "undefined" ? window : globalThis;
    const incidentsSource = g.INITIAL_INCIDENTS || (typeof INITIAL_INCIDENTS !== "undefined" ? INITIAL_INCIDENTS : []);
    const opSource = g.INITIAL_OPERATOR || (typeof INITIAL_OPERATOR !== "undefined" ? INITIAL_OPERATOR : {});
    const volSource = g.INITIAL_VOLUNTEER || (typeof INITIAL_VOLUNTEER !== "undefined" ? INITIAL_VOLUNTEER : {});
    const auditSource = g.INITIAL_AUDIT_LOGS || (typeof INITIAL_AUDIT_LOGS !== "undefined" ? INITIAL_AUDIT_LOGS : []);
    const repSource = g.INITIAL_REPORTED_ACCOUNTS || (typeof INITIAL_REPORTED_ACCOUNTS !== "undefined" ? INITIAL_REPORTED_ACCOUNTS : []);

    this.incidents = incidentsSource.map((i) => ({ ...i }));
    this.operator = { ...opSource };
    this.volunteer = { ...volSource };
    this.auditLogs = auditSource.map((l) => ({ ...l }));
    this.reportedAccounts = repSource.map((a) => ({ ...a }));
  }

  _busCreate() { return (typeof window !== "undefined" && window.EventBusCreate) || (typeof require === "function" ? require("./bus/incident_create.js") : null); }
  _busTrans() { return (typeof window !== "undefined" && window.EventBusTransitions) || (typeof require === "function" ? require("./bus/incident_transitions.js") : null); }

  on(event, callback) {
    if (!this.listeners.has(event)) this.listeners.set(event, new Set());
    this.listeners.get(event).add(callback);
    return () => this.off(event, callback);
  }

  off(event, callback) { if (this.listeners.has(event)) this.listeners.get(event).delete(callback); }

  emit(event, data) {
    this.busEventCount++;
    this._notifyBusCounter();
    if (!this.listeners.has(event)) return;
    for (const callback of this.listeners.get(event)) {
      try { callback(data); } catch (err) { console.error(`Error in listener for ${event}:`, err); }
    }
  }

  _notifyBusCounter() {
    const el = typeof document !== "undefined" ? document.getElementById("bus-count") : null;
    if (el) el.textContent = String(this.busEventCount);
    if (this.listeners.has("BUS_COUNT_UPDATED")) {
      for (const cb of this.listeners.get("BUS_COUNT_UPDATED")) cb(this.busEventCount);
    }
  }

  _getCurrentTime() {
    const d = new Date();
    return `${d.getHours().toString().padStart(2, "0")}:${d.getMinutes().toString().padStart(2, "0")}:${d.getSeconds().toString().padStart(2, "0")}`;
  }

  getIncidents() { return [...this.incidents]; }
  replaceIncidents(incidents) { this.incidents = incidents; this.emit("INCIDENTS_REPLACED", incidents); }
  getIncident(id) { return this.incidents.find((i) => i.id === id) || null; }
  getVolunteer() { return { ...this.volunteer }; }
  getOperator() { return { ...this.operator }; }
  getAuditLogs() { return [...this.auditLogs]; }
  replaceAuditLogs(logs) { this.auditLogs = Array.isArray(logs) ? logs : []; this.emit("AUDIT_LOGS_REPLACED", this.auditLogs); }
  getStats() {
    return {
      total: this.incidents.length,
      p1Count: this.incidents.filter((i) => i.urgency === "P1").length,
      needsReview: this.incidents.filter((i) => i.status === "acknowledged" || i.status === "broadcast").length,
      resolved: this.incidents.filter((i) => i.status === "resolved").length,
    };
  }

  createSOSIncident(opts = {}) { return this._busCreate().buildSosIncident(this, opts); }
  createRegularIncident(opts = {}) { return this._busCreate().buildRegularIncident(this, opts); }
  acceptTask(incidentId, volunteerId = "VOL-081") { return this._busTrans().acceptTask(this, incidentId, volunteerId); }
  acceptVolunteerOffer(incidentId, volunteerId = "VOL-081") { return this.acceptTask(incidentId, volunteerId); }
  rejectTask(incidentId, volunteerId = "VOL-081") { return this._busTrans().rejectTask(this, incidentId, volunteerId); }
  rejectVolunteerOffer(incidentId, volunteerId = "VOL-081") { return this.rejectTask(incidentId, volunteerId); }
  overrideTriage(incidentId, p2, p3, p4) { return this._busTrans().overrideTriage(this, incidentId, p2, p3, p4); }
  separateCluster(a1, a2, r = "Beda sumber bahaya", op = "Operator-1 (Admin UI)") { return this._busTrans().separateCluster(this, a1, a2, r, op); }
  resolveIncident(incidentId, op = "Operator-1 (Admin UI)") { return this._busTrans().resolveIncident(this, incidentId, op); }
  setIncidentStatus(id, st, r = "", op = "Operator-1 (Admin UI)") { return this._busTrans().setIncidentStatus(this, id, st, r, op); }

  logAudit(actor, action, details, incidentId = null) {
    const seq = this.auditLogs.length + 1;
    const g = typeof window !== "undefined" ? window : globalThis;
    const devId = g.COMMENCYS_ADMIN_DEVICE_ID || null;
    const entry = {
      id: `LOG-${seq.toString().padStart(3, "0")}`,
      at: new Date().toISOString(),
      time: this._getCurrentTime(),
      actor,
      ...(devId ? { device_id: devId } : {}),
      action,
      details,
      incidentId,
    };
    this.auditLogs.push(entry);
    this.emit("AUDIT_LOG_ADDED", entry);
    return entry;
  }
}

const eventBus = new EventBusService();
if (typeof window !== "undefined") { window.EventBusService = EventBusService; window.eventBus = eventBus; }
