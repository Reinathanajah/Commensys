import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../models/assignment_offer.dart';
import '../../models/directory_member.dart';
import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/app_config.dart';
import '../../services/audio/incident_audio_player_service.dart';
import '../../services/auth_session_service.dart';
import '../../services/live_location_controller.dart';
import '../../services/reporter_coherence_controller.dart';
import '../../services/websocket_service.dart';
import '../../widgets/sos/home/calendar/home_calendar_models.dart';
import '../../widgets/sos/home/home_ticket_entry.dart';
import '../../widgets/sos/home/stats/home_stat_models.dart';
import 'sos_controller_helpers.dart';
import 'sos_directory_actions.dart';
import 'sos_dispatch_helper.dart';
import 'sos_draft_controller.dart';
import 'sos_home_calendar_helper.dart';
import 'sos_home_tickets_helper.dart';

/// Holds SOS screen workflow state, countdown/pipeline timers, and actions.
class SosScreenController extends ChangeNotifier {
  final ApiClient api;
  final CoordinationSocket? socket;
  final AuthSessionService? authSession;
  final LiveLocationController? liveLocation;
  final ReporterCoherenceController? coherence;
  final IncidentAudioPlayerService? audioPlayer;
  final void Function(String message, {bool isSuccess})? onFeedback;

  final SosDraftController draft = SosDraftController();
  final MapController mapController = MapController();

  String? selectedCategory;
  int gpsAccuracy = 12;
  Incident? activeIncident;
  bool isNotificationOn = true;
  String reporterMode = 'sos';
  String? activeBgOverlay, directoryError, homeTicketsError;
  List<DirectoryMember> directoryMembers = const <DirectoryMember>[];
  List<AssignmentOffer> homeOffers = const <AssignmentOffer>[];
  List<Incident> homeFallbackIncidents = const <Incident>[];
  HomeCalendarData serverHomeCalendar = const HomeCalendarData(), homeCalendar = const HomeCalendarData();
  HomeStatsData homeStats = const HomeStatsData();
  bool isDirectoryLoading = false, isHomeTicketsLoading = false, isCalendarSyncInFlight = false;
  int countdownSeconds = 3;

  Timer? _countdownTimer, _pipelineTimer;
  StreamSubscription<Map<String, dynamic>>? _socketSub;
  VoidCallback? _detachSessionCalendarSync;
  bool isDisposed = false;

  SosScreenController({
    required this.api, this.socket, this.authSession, this.liveLocation,
    this.coherence, this.audioPlayer, this.onFeedback,
  }) {
    _socketSub = attachSosSocketListener(this, socket, coherence);
    coherence?.addListener(_onCoherenceChanged);
    AppConfig.baseUrlListenable.addListener(_onBaseUrlChanged);
    _detachSessionCalendarSync = attachSosSessionCalendarSync(this);
    unawaited(hydrateSosDevicePrefs(this));
    unawaited(reloadHomeTickets(this));
  }

  void _onBaseUrlChanged() => unawaited(reloadHomeTickets(this));
  void _onCoherenceChanged() => onSosCoherenceCalendarSync(this);

  List<HomeTicketEntry> get homeTicketEntries => mergeHomeTicketEntries(coherence?.recentIncidents ?? homeFallbackIncidents, homeOffers);
  Future<void> refreshHomeTickets() => reloadHomeTickets(this);
  Future<void> refreshHomeCalendar() => reloadHomeCalendar(this);
  Future<void> refreshHomeStats() => reloadHomeStats(this);
  Future<void> decideHomeTicket(HomeTicketEntry e, String action) => performHomeTicketDecision(this, e, action);

  Future<void> setNotificationEnabled(bool enabled) async {
    mutate(() => isNotificationOn = enabled);
    await saveSosDevicePref(sosPrefNotificationKey, enabled);
  }

  void mutate(VoidCallback fn) {
    if (isDisposed) return;
    fn();
    notifyListeners();
  }

  void setMode(String mode) {
    mutate(() => reporterMode = mode);
    if (mode == 'community' && directoryMembers.isEmpty) loadDirectory();
  }

  Future<void> loadDirectory() => reloadSosDirectory(this);

  void trackIncident(Incident incident) {
    mutate(() => activeIncident = incident);
    _pipelineTimer?.cancel();
    _pipelineTimer = startSosPipelinePolling(
      incident: incident, coherence: coherence, getCurrent: () => activeIncident,
      isDisposed: () => isDisposed, onUpdate: (updated) => mutate(() => activeIncident = updated),
    );
  }

  void resetIncident() { _pipelineTimer?.cancel(); mutate(() => activeIncident = null); }

  void triggerSosCountdown() {
    HapticFeedback.heavyImpact();
    mutate(() { reporterMode = 'countdown'; countdownSeconds = 3; });
    _countdownTimer?.cancel();
    _countdownTimer = startSosCountdownTimer(
      isDisposed: () => isDisposed,
      getSeconds: () => countdownSeconds,
      onTick: (next) => mutate(() => countdownSeconds = next),
      onComplete: () { dispatchSosReport(); mutate(() => reporterMode = 'sos'); },
    );
  }

  void abortCountdown() { _countdownTimer?.cancel(); mutate(() => reporterMode = 'sos'); }

  Future<void> dispatchSosReport() => dispatchControllerSos(this);
  Future<void> submitFormReport() => submitControllerForm(this);

  @override
  void dispose() {
    isDisposed = true;
    AppConfig.baseUrlListenable.removeListener(_onBaseUrlChanged);
    coherence?.removeListener(_onCoherenceChanged);
    _detachSessionCalendarSync?.call();
    _countdownTimer?.cancel();
    _pipelineTimer?.cancel();
    _socketSub?.cancel();
    draft.dispose();
    mapController.dispose();
    super.dispose();
  }
}
