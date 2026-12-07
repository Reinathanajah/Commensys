import 'dart:async';

import 'package:flutter/material.dart';

import '../../../models/incident.dart';
import '../../../services/api/api_http_exception.dart';
import '../../../services/api_client.dart';
import '../../../services/app_error_logger.dart';
import '../../../services/audio/incident_audio_player_service.dart';
import '../../../services/auth_session_service.dart';
import '../../../services/calls/call_models.dart';
import '../../../services/calls/call_signaling_controller.dart';
import '../../../services/relations/user_relations_controller.dart';
import '../../../services/websocket_service.dart';
import '../../alerts/lapis_legit_stripes.dart';
import '../../calls/call_scope.dart';
import '../../profile/profile_motion.dart';
import 'home_ticket_entry.dart';
import 'ticket_pile/ticket_reporter_profile_data.dart';
import 'ticket_pile/ticket_reporter_profile_view.dart';
import 'ticket_pile/volunteers/ticket_detail_dialog_views.dart';
import 'ticket_pile/volunteers/ticket_detail_participants_loader.dart';

Future<void> showHomeTicketDetailDialog(
  BuildContext context, {
  required HomeTicketEntry entry, required String userRole, String? currentUserId, IncidentAudioPlayerService? audioPlayer, String? authorizationHeader,
  ApiClient? api, AuthSessionService? authSession, UserRelationsController? relations, CallSignalingController? calls, CoordinationSocket? socket,
  List<Incident> allIncidents = const <Incident>[], String? posterAvatarData, String? posterAvatarColor,
  Future<bool> Function(CallMediaMode mode, String targetUserId)? onStartCall,
  Future<void> Function(String actionType)? onDecision, VoidCallback? onOpenMap,
}) => showProfileGenieDialog<void>(
  context, barrierLabel: 'Detail Tiket', beginScale: 0.92,
  builder: (_) => HomeTicketDetailDialog(
    entry: entry, userRole: userRole, currentUserId: currentUserId, audioPlayer: audioPlayer, authorizationHeader: authorizationHeader,
    api: api, authSession: authSession, relations: relations, calls: calls ?? CallScope.maybeOf(context), socket: socket, allIncidents: allIncidents,
    posterAvatarData: posterAvatarData, posterAvatarColor: posterAvatarColor, onStartCall: onStartCall, onDecision: onDecision, onOpenMap: onOpenMap,
  ),
);

class HomeTicketDetailDialog extends StatefulWidget {
  final HomeTicketEntry entry;
  final String userRole;
  final String? currentUserId, authorizationHeader, posterAvatarData, posterAvatarColor;
  final IncidentAudioPlayerService? audioPlayer; final ApiClient? api; final AuthSessionService? authSession;
  final UserRelationsController? relations; final CallSignalingController? calls; final CoordinationSocket? socket;
  final List<Incident> allIncidents;
  final Future<bool> Function(CallMediaMode mode, String targetUserId)? onStartCall;
  final Future<void> Function(String actionType)? onDecision;
  final VoidCallback? onOpenMap;

  const HomeTicketDetailDialog({
    super.key, required this.entry, required this.userRole, this.currentUserId, this.audioPlayer, this.authorizationHeader,
    this.api, this.authSession, this.relations, this.calls, this.socket, this.allIncidents = const <Incident>[],
    this.posterAvatarData, this.posterAvatarColor, this.onStartCall, this.onDecision, this.onOpenMap,
  });

  @override
  State<HomeTicketDetailDialog> createState() => _HomeTicketDetailDialogState();
}

class _HomeTicketDetailDialogState extends State<HomeTicketDetailDialog> {
  final GlobalKey _primaryBoxMeasureKey = GlobalKey();
  bool _busy = false, _calling = false, _showProfile = false, _savingMute = false, _savingEventBlock = false, _savingBlock = false;
  late TicketReporterProfileData _profile;
  late EventParticipantsState _participants;
  EventVolunteerParticipant? _selectedVolunteer;
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  Future<void>? _profileFetch;
  Size? _lockedBoxSize;

  String get _auth => (widget.authorizationHeader?.trim().isNotEmpty == true) ? widget.authorizationHeader!.trim() : (widget.authSession?.currentSession?.authorizationHeader ?? '').trim();
  String get _viewerId => (widget.currentUserId?.trim().isNotEmpty == true) ? widget.currentUserId!.trim() : (widget.authSession?.currentSession?.userId ?? '').trim();

  @override
  void initState() {
    super.initState();
    _profile = buildInitialReporterProfile(incident: widget.entry.incident, session: widget.authSession?.currentSession, allIncidents: widget.allIncidents, avatarData: widget.posterAvatarData, avatarColor: widget.posterAvatarColor, relations: widget.relations, isLoading: widget.api != null && _auth.isNotEmpty);
    final seed = seedEventParticipantsFromEntry(widget.entry);
    _participants = EventParticipantsState(volunteers: seed.volunteers, acceptedIds: seed.acceptedIds, isActive: seed.isActive, loading: widget.api != null && _auth.isNotEmpty);
    widget.relations?.addListener(_onRelationsChanged);
    _profileFetch = _fetchReporterProfile();
    unawaited(_refreshParticipants());
    _wsSub = (widget.socket?.messages ?? widget.calls?.incidentFrames)?.listen((frame) {
      final updated = parseWsParticipantsUpdate(frame: frame, eventId: widget.entry.incident.id, current: _participants);
      if (updated != null && mounted) setState(() => _participants = updated);
    });
  }

  @override
  void dispose() { widget.relations?.removeListener(_onRelationsChanged); _wsSub?.cancel(); super.dispose(); }

  void _onRelationsChanged() {
    final rel = widget.relations;
    if (!mounted || rel == null) return;
    final evId = widget.entry.incident.id;
    setState(() {
      _profile = applyRelationSnapshot(_profile, rel, eventId: evId);
      final v = _selectedVolunteer;
      if (v != null && v.userId != _viewerId) {
        final updated = v.copyWith(
          isMutedByMe: rel.isMuted(v.userId),
          isCallBlockedByMe: rel.isCallBlockedByMe(v.userId),
          isEventCallBlockedByMe: rel.isEventCallBlockedByMe(v.userId, evId),
        );
        _selectedVolunteer = updated;
        _participants = EventParticipantsState(
          volunteers: [for (final item in _participants.volunteers) item.userId == updated.userId ? updated : item],
          acceptedIds: _participants.acceptedIds,
          isActive: _participants.isActive,
          loading: _participants.loading,
        );
      }
    });
    if (!_profile.isCallBlocked && _profile.phone == null) _profileFetch = _fetchReporterProfile();
  }

  Future<void> _fetchReporterProfile() async {
    final api = widget.api, auth = _auth;
    if (api == null || auth.isEmpty) return;
    try { final raw = await api.fetchIncidentReporterProfile(ticketId: widget.entry.incident.id, authorizationHeader: auth); if (mounted) setState(() => _profile = _profile.mergeFromBackend(raw)); }
    on ApiHttpException catch (err) { _stopLoadingProfile(err); } on Exception catch (err) { _stopLoadingProfile(err); }
  }
  void _stopLoadingProfile(Object err) { recordHandledError('TicketRepProfile', err); if (mounted && _profile.isLoading) setState(() => _profile = _profile.copyWith(isLoading: false)); }
  Future<void> _refreshParticipants() async {
    final next = await fetchEventParticipantsState(incident: widget.entry.incident, api: widget.api, authHeader: _auth);
    if (!mounted) return;
    setState(() {
      _participants = next;
      if (_selectedVolunteer != null) {
        for (final item in next.volunteers) {
          if (item.userId == _selectedVolunteer!.userId) {
            _selectedVolunteer = item;
            break;
          }
        }
      }
    });
  }
  void _applyLocalVolunteerRelation(String targetId, {required bool isMute, bool isEventBlock = false, required bool next}) {
    EventVolunteerParticipant patch(EventVolunteerParticipant item) {
      if (item.userId != targetId) return item;
      if (isMute) return item.copyWith(isMutedByMe: next);
      return isEventBlock ? item.copyWith(isEventCallBlockedByMe: next) : item.copyWith(isCallBlockedByMe: next);
    }
    if (_selectedVolunteer != null) _selectedVolunteer = patch(_selectedVolunteer!);
    _participants = EventParticipantsState(
      volunteers: [for (final item in _participants.volunteers) patch(item)],
      acceptedIds: _participants.acceptedIds,
      isActive: _participants.isActive,
      loading: _participants.loading,
    );
  }

  Future<void> _recordProfileEncounter(String targetId) async {
    final api = widget.api, auth = _auth;
    if (api == null || auth.isEmpty || targetId.isEmpty || targetId == _viewerId || targetId.startsWith('usr_adm')) return;
    try {
      await api.recordUserEncounter(targetUserId: targetId, eventId: widget.entry.incident.id, source: 'profile_view', authorizationHeader: auth);
    } on ApiHttpException catch (err) { ignoreExpectedCleanup('Encounter.record', err); } on Exception catch (err) { ignoreExpectedCleanup('Encounter.record', err); }
  }

  Future<void> _toggleRelation({required bool isMute, required bool next}) async {
    final vol = _selectedVolunteer;
    final targetId = (vol != null ? vol.userId : (_profile.userId ?? '')).trim();
    final isSelf = vol != null ? targetId == _viewerId : _profile.isSelf;
    if (targetId.isEmpty || isSelf) return;
    if (isMute && next) {
      // Crucial: Hide Event immediately genie-outs the modal, removes event cards gracefully, and auto-abandons backend.
      unawaited(executeReporterRelationToggle(targetId: targetId, isMute: true, next: true, relations: widget.relations, api: widget.api, authHeader: _auth));
      if (mounted) Navigator.of(context).maybePop();
      return;
    }
    void setSaving(bool s, bool v) => setState(() {
      if (isMute) { _savingMute = s; } else { _savingBlock = s; }
      if (vol != null) { _applyLocalVolunteerRelation(targetId, isMute: isMute, next: v); }
      else { _profile = isMute ? _profile.copyWith(isMutedByMe: v) : _profile.copyWith(isCallBlockedByMe: v, clearPhone: v); }
    });
    setSaving(true, next);
    final ok = await executeReporterRelationToggle(targetId: targetId, isMute: isMute, next: next, relations: widget.relations, api: widget.api, authHeader: _auth);
    if (!mounted) return;
    setSaving(false, ok ? next : !next);
    if (!ok) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Gagal memperbarui preferensi pengguna.')));
  }

  Future<void> _toggleEventCallBlock(bool next) async {
    final vol = _selectedVolunteer;
    final targetId = (vol != null ? vol.userId : (_profile.userId ?? '')).trim();
    final isSelf = vol != null ? targetId == _viewerId : _profile.isSelf;
    if (targetId.isEmpty || isSelf) return;
    void setSaving(bool s, bool v) => setState(() {
      _savingEventBlock = s;
      if (vol != null) { _applyLocalVolunteerRelation(targetId, isMute: false, isEventBlock: true, next: v); }
      else { _profile = _profile.copyWith(isEventCallBlockedByMe: v, clearPhone: v); }
    });
    setSaving(true, next);
    final ok = await executeEventCallBlockToggle(eventId: widget.entry.incident.id, targetId: targetId, next: next, relations: widget.relations, api: widget.api, authHeader: _auth);
    if (!mounted) return;
    setSaving(false, ok ? next : !next);
    if (!ok) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Gagal memperbarui blokir panggilan event ini.')));
  }

  Future<void> _startParticipantCall(CallMediaMode mode, {required String targetUserId, required String targetName, String? avatarData, String? avatarColor}) async {
    if (_calling) return;
    setState(() => _calling = true);
    try { final ok = await dispatchEventParticipantCall(context, calls: widget.calls ?? CallScope.maybeOf(context), onStartCall: widget.onStartCall, mode: mode, incident: widget.entry.incident, targetUserId: targetUserId, targetName: targetName, targetAvatarData: avatarData, targetAvatarColor: avatarColor); if (ok && mounted) Navigator.of(context).pop(); }
    finally { if (mounted) setState(() => _calling = false); }
  }
  Future<void> _handleDecision(String action) async {
    if (widget.onDecision == null || _busy) return;
    setState(() => _busy = true);
    var popped = false;
    try { await widget.onDecision!(action); if (mounted) { popped = true; Navigator.of(context).pop(); } }
    finally { if (mounted && !popped) setState(() => _busy = false); }
  }
  void _openProfile({EventVolunteerParticipant? volunteer}) {
    final sz = _primaryBoxMeasureKey.currentContext?.size;
    if (volunteer == null) _profileFetch ??= _fetchReporterProfile();
    final targetId = (volunteer != null ? volunteer.userId : (_profile.userId ?? widget.entry.incident.reporterRef ?? '')).trim();
    unawaited(_recordProfileEncounter(targetId));
    setState(() { if (sz != null && sz.height > 0 && sz.width > 0) _lockedBoxSize = sz; _selectedVolunteer = volunteer; _showProfile = true; });
  }
  @override
  Widget build(BuildContext context) {
    final viewH = MediaQuery.maybeSizeOf(context)?.height ?? 800, disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false, maxH = (viewH * 0.9).clamp(280.0, 760.0);
    final activeCallIds = (widget.calls ?? CallScope.maybeOf(context))?.activeCallParticipantIds ?? const <String>{};
    final profilePane = buildTicketDetailProfilePane(incident: widget.entry.incident, viewerId: _viewerId, reporterProfile: _profile, selectedVolunteer: _selectedVolunteer, participants: _participants, relations: widget.relations, canManageRelations: _auth.isNotEmpty && (widget.api != null || widget.relations != null), savingMute: _savingMute, savingEventBlock: _savingEventBlock, savingBlock: _savingBlock, calling: _calling, activeCallUserIds: activeCallIds, onToggleRelation: _toggleRelation, onToggleEventCallBlock: _toggleEventCallBlock, onCallParticipant: _startParticipantCall, onBackFromReporter: () => setState(() => _showProfile = false), onBackFromVolunteer: () => setState(() { _selectedVolunteer = null; _showProfile = false; }));
    final hasOtherActive = _viewerId.isNotEmpty && findActiveAcceptedIncident(widget.allIncidents, _viewerId, excludeIncidentId: widget.entry.incident.id) != null;
    final eventPane = buildTicketDetailEventPane(entry: widget.entry, userRole: widget.userRole, viewerId: _viewerId, authorizationHeader: widget.authorizationHeader, audioPlayer: widget.audioPlayer, profile: _profile, participants: _participants, relations: widget.relations, busy: _busy, calling: _calling, hasOtherActiveAccepted: hasOtherActive, activeCallUserIds: activeCallIds, onCallParticipant: _startParticipantCall, onOpenReporterProfile: () => _openProfile(), onOpenVolunteerProfile: (v) => _openProfile(volunteer: v), onClose: () => Navigator.of(context).pop(), onDecision: widget.onDecision == null ? null : _handleDecision, onOpenMap: widget.onOpenMap == null ? null : () { Navigator.of(context).pop(); widget.onOpenMap!(); });
    return buildTicketDetailDialogFrame(measureKey: _primaryBoxMeasureKey, maxH: maxH, lockedSize: _showProfile ? _lockedBoxSize : null, disableAnim: disableAnim, child: _showProfile ? profilePane : eventPane);
  }
}
