/**
 * Pure mapper normalizing FastAPI Incident JSON & WebSocket lifecycle frames into CAD UI models.
 */
(function (root) {
  function _cloneVal(v) {
    if (Array.isArray(v)) return v.map((x) => (x && typeof x === "object" ? { ...x } : x));
    if (v && typeof v === "object") return { ...v };
    return v ?? null;
  }

  function _or(val, fallback) {
    return val || fallback;
  }

  function _nullish(val, fallback) {
    return val ?? fallback;
  }

  function _cloneArr(val) {
    return Array.isArray(val) ? [...val] : [];
  }

  function _mapTriageSection(ticket) {
    const advice = ticket.laya_advice;
    return {
      category: _or(ticket.category, "other"),
      rawCategory: _or(ticket.category, "other"),
      aiCategory: _nullish(ticket.ai_category, null),
      severity: _or(ticket.severity, "medium"),
      urgency: _or(ticket.urgency, _or(ticket.ai_suggested_urgency, "P3")),
      urgencySource: _or(ticket.urgency_source, "reporter"),
      aiConfidence: _nullish(ticket.ai_confidence, null),
      aiSuggestedUrgency: _nullish(ticket.ai_suggested_urgency, null),
      aiUrgencyConf: _nullish(ticket.ai_urgency_conf, null),
      aiRationale: _or(ticket.ai_rationale, _or(advice?.rationale, null)),
      aiModelVersion: _or(ticket.ai_model_version, _or(advice?.model_version, null)),
      aiProvider: _or(ticket.ai_provider, _or(advice?.provider, null)),
      triageStatus: _or(ticket.triage_status, "pending"),
      needsReview: Boolean(ticket.needs_review),
      layaAdvice: _cloneVal(advice),
    };
  }

  function _mapReporterAndMediaSection(ticket) {
    const contact = _or(ticket.reporter_phone, _or(ticket.reporterContact, null));
    const hasVoice = Boolean(ticket.is_voice_note) || Boolean(ticket.voice_url) || Boolean(ticket.voice_duration);
    return {
      reporterName: _or(ticket.reporter_name, "Anonim"),
      reporterRef: _or(ticket.reporter_ref, _or(ticket.reporter_user_id, null)),
      reporterEmail: _or(ticket.reporter_email, null),
      reporterJoinedAt: _or(ticket.reporter_joined_at, _or(ticket.created_at, null)),
      reporterAvatar: _or(ticket.reporter_avatar_data, null),
      reporterAvatarColor: _or(ticket.reporter_avatar_color, null),
      reporterPhone: contact,
      reporterContact: contact,
      reporterPhoneMasked: _or(ticket.reporter_phone_masked, null),
      isCallBlocked: Boolean(ticket.is_call_blocked),
      photoUrl: _or(ticket.photo_url, null),
      videoUrl: _or(ticket.video_url, null),
      mediaItems: Array.isArray(ticket.media_items) ? ticket.media_items.map((m) => ({ ...m })) : [],
      voiceUrl: _or(ticket.voice_url, null),
      voiceDuration: _or(ticket.voice_duration, null),
      voiceTranscript: _or(ticket.voice_transcript, null),
      mediaContextSummary: _or(ticket.media_context_summary, null),
      photoMeta: _cloneVal(ticket.photo_meta),
      isVoiceNote: hasVoice,
    };
  }

  function _mapWorkflowAndTimelineSection(ticket, createdAt, timeLabel) {
    const st = ticket.stage_timestamps;
    return {
      clusterId: _nullish(ticket.cluster_id, null),
      clusterMeta: _cloneVal(ticket.cluster_meta),
      clusterSplitLocked: Boolean(ticket.cluster_split_locked),
      deduplicatedInto: _nullish(ticket.deduplicated_into, null),
      offers: _cloneVal(_cloneArr(ticket.offers)),
      offeredTo: _nullish(ticket.offered_to, null),
      offeredToList: _cloneArr(ticket.offered_to_list),
      acceptedVolunteerIds: _cloneArr(ticket.accepted_volunteer_ids),
      acceptedBy: _nullish(ticket.accepted_by, null),
      status: _or(ticket.status, "acknowledged"),
      createdAt,
      timestamp: timeLabel,
      submissionDisplay: _or(ticket.submission_display, null),
      broadcastAt: _or(st?.broadcast, _or(ticket.broadcast_at, null)),
      resolvedAt: _or(ticket.resolved_at, _or(st?.resolved, null)),
      cancelledAt: _or(ticket.cancelled_at, _or(st?.cancelled, null)),
      tzOffsetMinutes: _nullish(ticket.tz_offset_minutes, null),
      pipelineStages: _cloneArr(ticket.pipeline_stages),
      stageTimestamps: st ? { ...st } : {},
    };
  }

  function normalizeIncidentFromApi(ticket) {
    if (!ticket || typeof ticket !== "object") return null;
    const rawLat = _nullish(ticket.latitude, _nullish(ticket.approx_latitude, -6.3627));
    const rawLng = _nullish(ticket.longitude, _nullish(ticket.approx_longitude, 106.8241));
    const createdAt = _or(ticket.created_at, null);
    const timeLabel = createdAt
      ? new Date(createdAt).toLocaleTimeString("id-ID", { hour: "2-digit", minute: "2-digit", second: "2-digit" })
      : _or(ticket.timestamp, "Baru saja");
    const desc = _or(ticket.description, _or(ticket.narrative, ""));
    return {
      ...ticket,
      id: String(_or(ticket.id, "")),
      title: _or(ticket.title, "Laporan Insiden"),
      narrative: desc,
      description: desc,
      lat: Number(rawLat),
      lng: Number(rawLng),
      locationPrecision: _or(ticket.location_precision, ticket.latitude != null ? "exact" : "coarse"),
      accuracyMeters: _nullish(ticket.accuracy_m, null),
      locationName: _or(ticket.location_name, "Lokasi laporan"),
      ..._mapTriageSection(ticket),
      ..._mapReporterAndMediaSection(ticket),
      ..._mapWorkflowAndTimelineSection(ticket, createdAt, timeLabel),
    };
  }

  const _WS_DIRECT_FIELDS = [
    ["status", "status"], ["urgency", "urgency"], ["urgency_source", "urgencySource"],
    ["ai_category", "aiCategory"], ["ai_confidence", "aiConfidence"],
    ["ai_suggested_urgency", "aiSuggestedUrgency"], ["ai_urgency_conf", "aiUrgencyConf"],
    ["ai_rationale", "aiRationale"], ["ai_model_version", "aiModelVersion"],
    ["ai_provider", "aiProvider"], ["triage_status", "triageStatus"],
    ["voice_transcript", "voiceTranscript"], ["media_context_summary", "mediaContextSummary"],
    ["video_url", "videoUrl"], ["offered_to", "offeredTo"], ["accepted_by", "acceptedBy"],
    ["deduplicated_into", "deduplicatedInto"], ["submission_display", "submissionDisplay"],
    ["reporter_phone_masked", "reporterPhoneMasked"], ["cluster_id", "clusterId"],
  ];
  const _WS_CLONE_FIELDS = [["laya_advice", "layaAdvice"], ["photo_meta", "photoMeta"], ["cluster_meta", "clusterMeta"]];
  const _WS_BOOL_FIELDS = [["needs_review", "needsReview"], ["is_call_blocked", "isCallBlocked"]];
  const _WS_ARRAY_FIELDS = [["offered_to_list", "offeredToList"], ["accepted_volunteer_ids", "acceptedVolunteerIds"]];

  function _applyFieldGroup(next, frame, pairs, transform) {
    for (const [src, dst] of pairs) {
      if (frame[src] !== undefined) next[dst] = transform ? transform(frame[src]) : frame[src];
    }
  }

  function _mergeStageTimestamps(next, rawSt) {
    if (!rawSt) return;
    const st = (next.stageTimestamps = { ...rawSt });
    if (st.broadcast) next.broadcastAt = st.broadcast;
    if (st.resolved) next.resolvedAt = st.resolved;
    if (st.cancelled) next.cancelledAt = st.cancelled;
  }

  function mergeWsFrameIntoIncident(existing, frame) {
    if (!existing || !frame) return existing;
    const next = { ...existing };
    _applyFieldGroup(next, frame, _WS_DIRECT_FIELDS);
    _applyFieldGroup(next, frame, _WS_CLONE_FIELDS, _cloneVal);
    _applyFieldGroup(next, frame, _WS_BOOL_FIELDS, Boolean);
    for (const [src, dst] of _WS_ARRAY_FIELDS) {
      if (Array.isArray(frame[src])) next[dst] = [...frame[src]];
    }
    if (Array.isArray(frame.media_items)) next.mediaItems = frame.media_items.map((m) => ({ ...m }));
    if (frame.type === "incident.cluster_split") {
      next.clusterId = null;
      next.clusterMeta = null;
      next.clusterSplitLocked = true;
    }
    _mergeStageTimestamps(next, frame.stage_timestamps);
    return next;
  }

  function upsertMappedIncident(bus, mapped) {
    if (!bus || !mapped) return;
    const list = bus.getIncidents();
    const idx = list.findIndex((i) => i.id === mapped.id);
    const nextList = idx >= 0
      ? list.map((item, i) => (i === idx ? mapped : item))
      : [mapped, ...list];
    bus.replaceIncidents(nextList);
    bus.emit("INCIDENT_UPDATED", mapped);
  }

  const exportsObj = { normalizeIncidentFromApi, mergeWsFrameIntoIncident, upsertMappedIncident };
  root.CadIncidentMapper = exportsObj;
  root.normalizeIncidentFromApi = normalizeIncidentFromApi;
  if (typeof module !== "undefined" && module.exports) module.exports = exportsObj;
})(typeof globalThis !== "undefined" ? globalThis : window);
