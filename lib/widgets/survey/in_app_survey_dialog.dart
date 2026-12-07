import 'package:animations/animations.dart';
import 'package:flutter/material.dart';

import '../../screens/survey/in_app_survey_controller.dart';
import '../../services/auth_session_service.dart';
import '../auth/widgets/commensys_canvas_backdrop.dart';
import '../profile/profile_motion.dart';
import 'survey_bottom_progress_bar.dart';
import 'survey_dialog_chrome.dart';
import 'survey_interest_step.dart';
import 'survey_profession_step.dart';

Future<bool?> showInAppSurveyDialog(
  BuildContext context, {required AuthSessionService? authSession, bool mandatory = false,
}) => showProfileGenieDialog<bool>(
  context,
  barrierDismissible: !mandatory,
  barrierLabel: 'Survey Profesi & Minat',
  builder: (_) => InAppSurveyDialog(authSession: authSession, mandatory: mandatory),
);

class InAppSurveyDialog extends StatefulWidget {
  final AuthSessionService? authSession;
  final VoidCallback? onCompleted;
  final bool mandatory;
  final bool isDialogRoute;
  const InAppSurveyDialog({
    super.key, required this.authSession, this.onCompleted, this.mandatory = false, this.isDialogRoute = true,
  });

  @override
  State<InAppSurveyDialog> createState() => _InAppSurveyDialogState();
}

class _InAppSurveyDialogState extends State<InAppSurveyDialog> {
  late final InAppSurveyController _ctrl = InAppSurveyController(authSession: widget.authSession);
  late final TextEditingController _profCtrl = TextEditingController(text: _ctrl.profession);
  late final TextEditingController _interestCtrl = TextEditingController(text: _ctrl.interestText);
  bool _exiting = false;
  late int _step = _ctrl.step;
  late bool _submitting = _ctrl.isSubmitting;
  late String? _error = _ctrl.errorMessage;

  static Widget _buildStepTransition(Widget child, Animation<double> anim, Animation<double> sec) => SharedAxisTransition(
    animation: anim, secondaryAnimation: sec, transitionType: SharedAxisTransitionType.horizontal,
    fillColor: Colors.transparent, child: child,
  );

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onCtrlChanged);
  }

  void _onCtrlChanged() {
    if (!mounted) return;
    if (_step == _ctrl.step && _submitting == _ctrl.isSubmitting && _error == _ctrl.errorMessage) return;
    setState(() { _step = _ctrl.step; _submitting = _ctrl.isSubmitting; _error = _ctrl.errorMessage; });
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onCtrlChanged);
    _profCtrl.dispose();
    _interestCtrl.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    if (!await _ctrl.submit() || !mounted) return;
    setState(() => _exiting = true);
    widget.onCompleted?.call();
    if (widget.isDialogRoute && Navigator.of(context).canPop()) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context), compact = media.size.width < 360;
    final dur = media.disableAnimations ? Duration.zero : const Duration(milliseconds: 280);
    final pad = EdgeInsets.symmetric(horizontal: compact ? 16 : 24, vertical: 20);
    final framelessBody = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 480, maxHeight: media.size.height * 0.9),
      child: Column(
        key: Key('survey_frameless_section_step_$_step'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: PageTransitionSwitcher(
                duration: dur,
                reverse: _step == 0,
                transitionBuilder: _buildStepTransition,
                child: KeyedSubtree(
                  key: ValueKey<int>(_step),
                  child: _step == 0
                      ? SurveyProfessionStepView(controller: _ctrl, textController: _profCtrl)
                      : SurveyInterestStepView(controller: _ctrl, textController: _interestCtrl),
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(fontFamily: 'Arial', fontSize: 12.5, color: Color(0xFFFEE2E2), fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 16),
          SurveyDialogFooter(
            step: _step,
            isSubmitting: _submitting,
            onBack: _ctrl.previousStep,
            onPrimary: _step == 0 ? _ctrl.nextStep : _handleSubmit,
          ),
          const SizedBox(height: 16),
          SurveyBottomProgressBar(fraction: _step == 0 ? 0.5 : 1.0),
        ],
      ),
    );
    return PopScope(
      canPop: !widget.mandatory,
      child: AnimatedSlide(
        duration: dur,
        offset: _exiting ? const Offset(-0.18, 0) : Offset.zero,
        child: AnimatedOpacity(
          duration: dur,
          opacity: _exiting ? 0.0 : 1.0,
          child: widget.isDialogRoute
              ? Dialog.fullscreen(
                  backgroundColor: Colors.transparent,
                  child: CommensysCanvasBackdrop(
                    child: SafeArea(
                      child: Center(child: Padding(padding: pad, child: framelessBody)),
                    ),
                  ),
                )
              : Padding(padding: pad, child: Material(type: MaterialType.transparency, child: framelessBody)),
        ),
      ),
    );
  }
}
