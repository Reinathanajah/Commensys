import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/auth_session_service.dart';
import '../services/audio/incident_audio_player_service.dart';
import '../services/live_location_controller.dart';
import '../services/media_capture_service.dart';
import '../services/relations/user_relations_controller.dart';
import '../services/reporter_coherence_controller.dart';
import '../services/websocket_service.dart';
import '../theme/app_tokens.dart';
import '../theme/feedback_snackbars.dart';
import '../widgets/sos/home/inform_event/inform_event_buffer_dialog.dart';
import 'sos/sos_main_stack.dart';
import 'sos/sos_screen_controller.dart';
import 'sos/sos_voice_helper.dart';

class SosScreen extends StatefulWidget {
  final ApiClient api;
  final CoordinationSocket? socket;
  final AuthSessionService? authSession;
  final LiveLocationController? liveLocation;
  final ReporterCoherenceController? coherence;
  final MediaCaptureService? mediaService;
  final IncidentAudioPlayerService? audioPlayer;
  final UserRelationsController? relations;
  final int quickSosTrigger, informEventTrigger;
  final VoidCallback? onOpenHistory;
  final VoidCallback? onSignOut;
  final VoidCallback? onOpenMap;

  const SosScreen({
    super.key, required this.api, this.socket, this.authSession, this.liveLocation,
    this.coherence, this.mediaService, this.audioPlayer, this.relations,
    this.quickSosTrigger = 0, this.informEventTrigger = 0,
    this.onOpenHistory, this.onSignOut, this.onOpenMap,
  });

  @override
  State<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends State<SosScreen> with WidgetsBindingObserver {
  late final SosScreenController _controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = SosScreenController(
      api: widget.api, socket: widget.socket, authSession: widget.authSession,
      liveLocation: widget.liveLocation, coherence: widget.coherence,
      audioPlayer: widget.audioPlayer,
      onFeedback: (message, {isSuccess = false}) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          isSuccess ? buildEventSuccessSnackBar(message) : SnackBar(content: Text(message), elevation: 0),
        );
      },
    );
  }

  @override
  void didUpdateWidget(covariant SosScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.quickSosTrigger != oldWidget.quickSosTrigger) {
      _scheduleInformModal(quickSos: true);
    } else if (widget.informEventTrigger != oldWidget.informEventTrigger) {
      _scheduleInformModal();
    }
  }

  void _scheduleInformModal({bool quickSos = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      openInformEventBufferDialog(
        context, controller: _controller, mediaService: widget.mediaService,
        initialEmergencySos: quickSos, initialCategory: quickSos ? 'Lainnya' : null,
        initialTitle: quickSos ? 'Darurat Cepat (SOS)' : null, initialStep: quickSos ? 1 : 0,
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) &&
        _controller.reporterMode == 'countdown') {
      _controller.abortCountdown();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  void _openVoiceModal() {
    openSosVoiceReportModal(
      context: context,
      isFormMode: () => _controller.reporterMode == 'form',
      onAttachFormVoice: (duration, data, mime) {
        _controller.draft.setVoice(
          duration: duration,
          data: data,
          mimeType: mime,
        );
      },
      api: widget.api,
      coherence: widget.coherence,
      authSession: widget.authSession,
      liveLocation: widget.liveLocation,
      fallbackGpsAccuracy: _controller.gpsAccuracy,
      selectedCategory: _controller.selectedCategory,
      onIncidentDispatched: _controller.trackIncident,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.navyCanvasTop,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => SosMainStack(
            controller: _controller,
            mediaService: widget.mediaService,
            audioPlayer: widget.audioPlayer,
            relations: widget.relations,
            onOpenMap: widget.onOpenMap,
            onSignOut: widget.onSignOut,
            onVoiceReportTap: _openVoiceModal,
          ),
        ),
      ),
    );
  }
}
