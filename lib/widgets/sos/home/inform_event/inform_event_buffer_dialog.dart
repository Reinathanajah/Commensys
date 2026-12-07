import 'dart:async';

import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../../../../models/incident.dart';
import '../../../../screens/sos/sos_screen_controller.dart';
import '../../../../services/api_client.dart';
import '../../../../services/auth_session_service.dart';
import '../../../../services/live_location_controller.dart';
import '../../../../services/reporter_coherence_controller.dart';
import '../../../../theme/app_tokens.dart';
import '../../../../theme/feedback_snackbars.dart';
import '../../../profile/profile_motion.dart';
import '../../../survey/survey_bottom_progress_bar.dart';
import 'inform_event_buffer_chrome.dart';
import 'inform_event_buffer_controller.dart';
import 'inform_event_part1_step.dart';
import 'inform_event_part2_step.dart';

Future<Incident?> openInformEventBufferDialog(
  BuildContext context, {
  SosScreenController? controller, ApiClient? api, AuthSessionService? authSession,
  LiveLocationController? liveLocation, ReporterCoherenceController? coherence, dynamic mediaService,
  AudioRecorder? voiceRecorder, bool initialEmergencySos = false, String? initialCategory, String? initialTitle, int initialStep = 0,
}) => showProfileGenieDialog<Incident?>(
  context,
  barrierLabel: 'Inform an Event',
  builder: (_) => InformEventBufferDialog(
    homeController: controller, api: api, authSession: authSession, liveLocation: liveLocation,
    coherence: coherence, mediaService: mediaService, voiceRecorder: voiceRecorder,
    initialEmergencySos: initialEmergencySos, initialCategory: initialCategory, initialTitle: initialTitle, initialStep: initialStep,
  ),
);

class InformEventBufferDialog extends StatefulWidget {
  final SosScreenController? homeController;
  final ApiClient? api;
  final AuthSessionService? authSession;
  final LiveLocationController? liveLocation;
  final ReporterCoherenceController? coherence;
  final dynamic mediaService;
  final AudioRecorder? voiceRecorder;
  final bool initialEmergencySos;
  final String? initialCategory, initialTitle;
  final int initialStep;
  const InformEventBufferDialog({
    super.key, this.homeController, this.api, this.authSession, this.liveLocation, this.coherence, this.mediaService,
    this.voiceRecorder, this.initialEmergencySos = false, this.initialCategory, this.initialTitle, this.initialStep = 0,
  });

  @override
  State<InformEventBufferDialog> createState() => _InformEventBufferDialogState();
}

class _InformEventBufferDialogState extends State<InformEventBufferDialog> {
  late final InformEventBufferController _ctrl = InformEventBufferController(
    homeController: widget.homeController, api: widget.api, authSession: widget.authSession,
    liveLocation: widget.liveLocation, coherence: widget.coherence, initialEmergencySos: widget.initialEmergencySos,
    initialCategory: widget.initialCategory, initialTitle: widget.initialTitle, initialStep: widget.initialStep,
  );
  bool _dissolving = false;
  late int _step = _ctrl.step;
  late bool _submitting = _ctrl.isSubmitting, _emergencyFooter = _ctrl.step == 1 && _ctrl.isEmergencySos;
  late bool _locating = _ctrl.isBusyLocation;
  late String? _error = _ctrl.errorMessage;

  static Widget _buildStepTransition(Widget child, Animation<double> anim, Animation<double> sec) => SharedAxisTransition(
    animation: anim, secondaryAnimation: sec, transitionType: SharedAxisTransitionType.horizontal,
    fillColor: Colors.transparent, child: child,
  );

  @override
  void initState() { super.initState(); _ctrl.addListener(_onCtrlChanged); }

  void _onCtrlChanged() {
    final nextEmergencyFooter = _ctrl.step == 1 && _ctrl.isEmergencySos;
    final unchanged = _step == _ctrl.step && _submitting == _ctrl.isSubmitting &&
        _locating == _ctrl.isBusyLocation && _error == _ctrl.errorMessage && _emergencyFooter == nextEmergencyFooter;
    if (!mounted || unchanged) return;
    setState(() { _step = _ctrl.step; _submitting = _ctrl.isSubmitting; _locating = _ctrl.isBusyLocation;
      _error = _ctrl.errorMessage; _emergencyFooter = nextEmergencyFooter; });
  }

  @override
  void dispose() { _ctrl.removeListener(_onCtrlChanged); _ctrl.dispose(); super.dispose(); }

  Future<void> _submitAndDissolve() async {
    final created = await _ctrl.submit(context: context);
    if (created == null || !mounted) return;
    setState(() => _dissolving = true);
    unawaited(widget.homeController?.refreshHomeTickets());
    const msg = 'Event berhasil dikirim ke koordinasi komunitas.';
    if (widget.homeController?.onFeedback != null) { widget.homeController!.onFeedback!(msg, isSuccess: true); }
    else { ScaffoldMessenger.maybeOf(context)?.showSnackBar(buildEventSuccessSnackBar(msg)); }
    if (Navigator.of(context).canPop()) Navigator.of(context).pop(created);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context), compact = media.size.width < 360;
    final dur = media.disableAnimations ? Duration.zero : const Duration(milliseconds: 280);
    return AnimatedSlide(
      duration: dur, offset: _dissolving ? const Offset(-0.14, 0) : Offset.zero,
      child: AnimatedOpacity(
        duration: dur, opacity: _dissolving ? 0.0 : 1.0,
        child: Dialog(
          backgroundColor: AppTokens.bgSurface, clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          insetPadding: EdgeInsets.symmetric(horizontal: compact ? 10 : 18, vertical: 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 680, maxHeight: media.size.height * 0.88),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(compact ? 14 : 20, 14, compact ? 14 : 20, 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                    InformEventDialogHeader(step: _step, isSubmitting: _submitting, onClose: () => Navigator.of(context).maybePop()),
                    const SizedBox(height: 10),
                    Flexible(
                      child: SingleChildScrollView(
                        child: PageTransitionSwitcher(
                          duration: dur, reverse: _step == 0, transitionBuilder: _buildStepTransition,
                          child: KeyedSubtree(
                            key: ValueKey<int>(_step),
                            child: _step == 0
                                ? InformEventPart1Step(controller: _ctrl)
                                : InformEventPart2Step(controller: _ctrl, mediaService: widget.mediaService, voiceRecorder: widget.voiceRecorder),
                          ),
                        ),
                      ),
                    ),
                    if (_error != null) InformEventErrorBanner(message: _error!),
                    const SizedBox(height: 12),
                    InformEventDialogFooter(
                      step: _step, isEmergencySos: _emergencyFooter, isSubmitting: _submitting, isLocating: _locating,
                      onBack: _ctrl.previousStep, onPrimary: _step == 0 ? _ctrl.nextStep : _submitAndDissolve,
                    ),
                  ]),
                ),
              ),
              SurveyBottomProgressBar(fraction: _step == 0 ? 0.5 : 1.0),
            ]),
          ),
        ),
      ),
    );
  }
}
