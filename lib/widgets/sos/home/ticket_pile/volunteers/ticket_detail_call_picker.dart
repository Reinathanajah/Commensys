import 'package:flutter/material.dart';

import '../../../../../services/calls/call_models.dart';
import '../../../../../theme/app_tokens.dart';
import '../ticket_detail_tactile_button.dart';

/// Call button that slides right with animation to reveal 2 circular Voice & Video call buttons.
class TicketDetailCallPicker extends StatefulWidget {
  final bool isBusy, isDisabled, showDisabledCaption;
  final String? disabledReason;
  final double widthFactor;
  final ValueChanged<CallMediaMode>? onSelectCallMode;
  final Key buttonKey;

  const TicketDetailCallPicker({
    super.key,
    this.isBusy = false,
    this.isDisabled = false,
    this.showDisabledCaption = false,
    this.disabledReason,
    this.widthFactor = 0.40,
    this.onSelectCallMode,
    this.buttonKey = const Key('ticket_detail_call_btn'),
  });

  @override
  State<TicketDetailCallPicker> createState() => _TicketDetailCallPickerState();
}

class _TicketDetailCallPickerState extends State<TicketDetailCallPicker> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant TicketDetailCallPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isDisabled && _expanded) _expanded = false;
  }

  void _triggerMode(CallMediaMode mode) {
    setState(() => _expanded = false);
    widget.onSelectCallMode?.call(mode);
  }

  Widget _circleBtn({required Key key, required IconData icon, required String tooltip, required VoidCallback onTap}) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: InkWell(
          key: key,
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 40,
            height: 44,
            child: Center(
              child: Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTokens.royalBlueAccent,
                  boxShadow: [
                    BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 1.5)),
                    BoxShadow(color: Color(0x2E0A1938), offset: Offset(0, 4), blurRadius: 8),
                  ],
                ),
                child: Icon(icon, color: Colors.white, size: 17),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final animDur = disableAnim ? Duration.zero : const Duration(milliseconds: 220);
    final canOpen = !widget.isDisabled && widget.onSelectCallMode != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 300.0;
            final btnWidth = (maxW * widget.widthFactor).clamp(88.0, maxW);
            return Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Tooltip(
                  message: widget.isDisabled ? (widget.disabledReason ?? '') : 'Pilih Voice atau Video Call',
                  child: SizedBox(
                    width: btnWidth,
                    child: TicketDetailTactileButton(
                      key: widget.buttonKey,
                      icon: Icons.phone_rounded,
                      label: 'Call',
                      isBusy: widget.isBusy,
                      enabled: canOpen,
                      onTap: canOpen ? () => setState(() => _expanded = !_expanded) : null,
                    ),
                  ),
                ),
                Flexible(
                  child: ClipRect(
                    child: AnimatedSize(
                      duration: animDur,
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.centerLeft,
                      child: _expanded
                          ? TweenAnimationBuilder<double>(
                              key: const ValueKey<String>('call_picker_slide_in'),
                              tween: Tween<double>(begin: disableAnim ? 1.0 : 0.0, end: 1.0),
                              duration: animDur,
                              curve: Curves.easeOutCubic,
                              builder: (_, t, child) => Opacity(
                                opacity: t.clamp(0.0, 1.0),
                                child: Transform.translate(offset: Offset((1.0 - t) * -28.0, 0), child: child),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Row(
                                    key: const ValueKey<String>('call_picker_open'),
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _circleBtn(
                                        key: const Key('ticket_detail_voice_call_btn'),
                                        icon: Icons.smartphone_rounded,
                                        tooltip: 'Panggilan Suara',
                                        onTap: () => _triggerMode(CallMediaMode.voice),
                                      ),
                                      const SizedBox(width: 4),
                                      _circleBtn(
                                        key: const Key('ticket_detail_video_call_btn'),
                                        icon: Icons.videocam_rounded,
                                        tooltip: 'Panggilan Video',
                                        onTap: () => _triggerMode(CallMediaMode.video),
                                      ),
                                      IconButton(
                                        key: const Key('ticket_detail_call_collapse_btn'),
                                        tooltip: 'Tutup pilihan mode',
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints.tightFor(width: 28, height: 44),
                                        onPressed: () => setState(() => _expanded = false),
                                        icon: const Icon(Icons.close_rounded, size: 17, color: AppTokens.navyCanvasTop),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        if (widget.showDisabledCaption && widget.isDisabled && (widget.disabledReason ?? '').isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(widget.disabledReason!, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.inkSecondary, fontSize: 11.5, fontWeight: FontWeight.w600)),
        ],
      ],
    );
  }
}
