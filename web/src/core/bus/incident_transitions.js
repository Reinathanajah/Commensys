/** Commensys EventBus incident lifecycle, override, cluster split & resolve helpers. */
(function (root) {
  function acceptTask(bus, incidentId, volunteerId = "VOL-081") {
    const inc = bus.getIncident(incidentId);
    if (!inc) return false;
    inc.status = "accepted";
    bus.volunteer.status = "navigating";
    bus.volunteer.activeOfferId = incidentId;
    bus.volunteer.acceptedAt = bus._getCurrentTime();
    bus.logAudit("RELAWAN", "TUGAS_DITERIMA", `Relawan ${volunteerId} menerima penugasan ${incidentId}. Rute navigasi OSRM dan koordinat presisi dibuka.`, incidentId);
    bus.emit("INCIDENT_ACCEPTED", { incident: inc, volunteer: bus.volunteer });
    bus.emit("INCIDENT_UPDATED", inc);
    return true;
  }

  function rejectTask(bus, incidentId, volunteerId = "VOL-081") {
    const inc = bus.getIncident(incidentId);
    if (!inc) return false;
    inc.status = "rejected";
    bus.volunteer.status = "idle";
    bus.volunteer.activeOfferId = null;
    bus.logAudit("RELAWAN", "TUGAS_DITOLAK", `Relawan ${volunteerId} menolak penugasan ${incidentId}. Laporan dikembalikan ke antrean operator.`, incidentId);
    bus.emit("INCIDENT_REJECTED", { incident: inc, volunteer: bus.volunteer });
    bus.emit("INCIDENT_UPDATED", inc);
    return true;
  }

  function overrideTriage(bus, incidentId, param2, param3, param4) {
    const inc = bus.getIncident(incidentId);
    if (!inc) return false;
    const isObj = typeof param2 === "object" && param2 !== null;
    const urgency = isObj ? param2.urgency : param2;
    const category = isObj ? param2.category : param3;
    const reason = isObj ? param2.reason : param4;
    const operator = (isObj && param2.operator) || "Operator-1 (Admin UI)";
    const oldUrgency = inc.urgency;
    const oldCat = inc.category;
    if (urgency) inc.urgency = urgency;
    if (category) inc.category = category;
    inc.manuallyOverridden = true;
    bus.logAudit("OPERATOR", "KOREKSI_TRIASE_MANUAL", `${operator} mengoreksi ${incidentId}: Urgensi [${oldUrgency} ➔ ${inc.urgency}], Kategori [${oldCat} ➔ ${inc.category}]. Catatan: "${reason}"`, incidentId);
    bus.emit("TRIAGE_OVERRIDDEN", { incident: inc, reason, operator });
    bus.emit("INCIDENT_UPDATED", inc);
    return true;
  }

  function separateCluster(bus, arg1, arg2, reason = "Beda sumber bahaya", operator = "Operator-1 (Admin UI)") {
    const hasSecondId = arg2 && bus.getIncident(arg2);
    const incidentId = hasSecondId ? arg2 : arg1;
    const actualReason = !hasSecondId && typeof arg2 === "string" ? arg2 : reason;
    const inc = bus.getIncident(incidentId);
    if (!inc) return false;
    const prevCluster = inc.clusterId;
    inc.clusterId = null;
    bus.logAudit("OPERATOR", "PISAHKAN_KLASTER", `${operator} memisahkan ${incidentId} dari klaster ${prevCluster || "DBSCAN"}. Alasan: "${actualReason}".`, incidentId);
    bus.emit("CLUSTER_SEPARATED", { incidentId, clusterId: prevCluster });
    bus.emit("INCIDENT_UPDATED", inc);
    return true;
  }

  function resolveIncident(bus, incidentId, operator = "Operator-1 (Admin UI)") {
    const inc = bus.getIncident(incidentId);
    if (!inc) return false;
    inc.status = "resolved";
    if (bus.volunteer.activeOfferId === incidentId) {
      bus.volunteer.status = "idle";
      bus.volunteer.activeOfferId = null;
    }
    bus.logAudit("OPERATOR", "INSIDEN_SELESAI", `Penanganan ${incidentId} dinyatakan selesai dan ditutup oleh ${operator}.`, incidentId);
    bus.emit("INCIDENT_RESOLVED", inc);
    bus.emit("INCIDENT_UPDATED", inc);
    return true;
  }

  function setIncidentStatus(bus, incidentId, status, reason = "", operator = "Operator-1 (Admin UI)") {
    const inc = bus.getIncident(incidentId);
    if (!inc) return false;
    const oldStatus = inc.status;
    inc.status = status;
    if ((status === "resolved" || status === "cancelled" || status === "closed") && bus.volunteer.activeOfferId === incidentId) {
      bus.volunteer.status = "idle";
      bus.volunteer.activeOfferId = null;
    }
    const reasonText = reason ? ` Catatan: "${reason}"` : "";
    bus.logAudit("OPERATOR", "STATUS_BERUBAH", `Status ${incidentId} diperbarui dari [${oldStatus}] menjadi [${status.toUpperCase()}] oleh ${operator}.${reasonText}`, incidentId);
    bus.emit("INCIDENT_UPDATED", inc);
    return true;
  }

  const exportsObj = { acceptTask, rejectTask, overrideTriage, separateCluster, resolveIncident, setIncidentStatus };
  root.EventBusTransitions = exportsObj;
  if (typeof module !== "undefined" && module.exports) module.exports = exportsObj;
})(typeof globalThis !== "undefined" ? globalThis : window);
