/** Commensys EventBus incident creation helpers (SOS & Formal Report). */
(function (root) {
  function buildSosIncident(bus, { lat = -6.2, lng = 106.82, locationName = "Lokasi Terpantau", accuracyMeters = 12 } = {}) {
    const seq = bus.incidents.length + 1;
    const id = `INC-2026-${seq.toString().padStart(3, "0")}`;
    const timestamp = `${bus._getCurrentTime().slice(0, 5)} WIB`;
    const newIncident = {
      id,
      title: "Panggilan Darurat Kritis (P1 SOS)",
      category: "Medis",
      urgency: "P1",
      status: "acknowledged",
      lat,
      lng,
      locationName,
      accuracyMeters,
      timestamp,
      narrative: "Pemicu SOS darurat kritis dipicu oleh pelapor melalui tombol panik aplikasi mobile. Sensor GPS perangkat mencatat koordinat saat tombol ditekan.",
      photoUrl: null,
      clusterId: null,
      reporterContact: null,
      layaAdvice: { category: "Medis", urgency: "P1", confidence: 0.98, rationale: "Pemicu tombol SOS darurat dengan data telemetry GPS instan. Diklasifikasikan sebagai P1 Kritis." },
      manuallyOverridden: false,
    };
    bus.incidents.unshift(newIncident);
    bus.volunteer.activeOfferId = id;
    bus.volunteer.status = "offered";
    bus.logAudit("SISTEM", "SOS_DISIMPAN_ACKNOWLEDGED", `Laporan SOS ${id} tersimpan di server (HTTP 201). Koordinat: [${lat.toFixed(4)}, ${lng.toFixed(4)}].`, id);
    bus.emit("INCIDENT_ADDED", newIncident);
    bus.emit("VOLUNTEER_OFFER_UPDATED", bus.volunteer);
    return newIncident;
  }

  function buildRegularIncident(bus, { title, category, narrative, photoUrl = null, lat = -6.2, lng = 106.82, locationName = "Lokasi Terpantau", accuracyMeters = 15, isVoiceNote = false, voiceDuration = null } = {}) {
    const seq = bus.incidents.length + 1;
    const id = `INC-2026-${seq.toString().padStart(3, "0")}`;
    const timestamp = `${bus._getCurrentTime().slice(0, 5)} WIB`;
    const urgencyMap = { Kebakaran: ["P2", 0.92], Medis: ["P2", 0.88], Keamanan: ["P3", 0.82] };
    const [urgency, confidence] = urgencyMap[category] || ["P3", 0.85];
    const defaultPhoto = null;
    const newIncident = {
      id,
      title: title || (isVoiceNote ? "Catatan Suara (Voice Note)" : "Laporan Kejadian Warga"),
      category: category || "Lainnya",
      urgency,
      status: "acknowledged",
      lat,
      lng,
      locationName,
      accuracyMeters,
      timestamp,
      narrative: narrative || "Laporan insiden disampaikan warga melalui formulir aplikasi.",
      photoUrl: photoUrl || defaultPhoto,
      isVoiceNote,
      voiceDuration,
      clusterId: null,
      reporterContact: null,
      layaAdvice: { category, urgency, confidence, rationale: `Prediksi berdasarkan analisis teks kejadian warga (${category}). Saran non-binding bagi operator.` },
      manuallyOverridden: false,
    };
    bus.incidents.unshift(newIncident);
    bus.logAudit("PELAPOR", "FORMULIR_DISUBMIT", `Laporan baru ${id} dibuat (${category} - ${urgency}) via form mobile.`, id);
    bus.emit("INCIDENT_ADDED", newIncident);
    return newIncident;
  }

  const exportsObj = { buildSosIncident, buildRegularIncident };
  root.EventBusCreate = exportsObj;
  if (typeof module !== "undefined" && module.exports) module.exports = exportsObj;
})(typeof globalThis !== "undefined" ? globalThis : window);
