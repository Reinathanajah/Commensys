import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';

class CallVoiceStage extends StatefulWidget {
  final CallSessionInfo session;
  final String statusLabel;

  const CallVoiceStage({super.key, required this.session, required this.statusLabel});

  @override
  State<CallVoiceStage> createState() => _CallVoiceStageState();
}

class _CallVoiceStageState extends State<CallVoiceStage> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    if (disableAnim || isTest) {
      if (_pulse.isAnimating) _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Widget _buildStatusText(double progress) {
    const style = TextStyle(fontFamily: 'Arial', color: AppTokens.badgeIceTint, fontSize: 14, fontWeight: FontWeight.w700);
    final raw = widget.statusLabel;
    if (!raw.endsWith('...')) {
      return Text(raw, key: const Key('call_voice_status_text'), style: style);
    }
    final base = raw.substring(0, raw.length - 3);
    final dotCount = (progress * 3).floor().clamp(0, 2) + 1;
    final visibleDots = '.' * dotCount;
    final hiddenDots = '.' * (3 - dotCount);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: base),
          TextSpan(text: visibleDots),
          if (hiddenDots.isNotEmpty)
            TextSpan(text: hiddenDots, style: style.copyWith(color: Colors.transparent)),
        ],
      ),
      key: const Key('call_voice_status_text'),
      textAlign: TextAlign.center,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) {
            final t = _pulse.value;
            final beat = t < 0.22
                ? Curves.easeOut.transform(t / 0.22)
                : (t < 0.44
                    ? 1.0 - Curves.easeIn.transform((t - 0.22) / 0.22)
                    : (t < 0.62
                        ? 0.65 * Curves.easeOut.transform((t - 0.44) / 0.18)
                        : (t < 0.84 ? 0.65 * (1.0 - Curves.easeIn.transform((t - 0.62) / 0.22)) : 0.0)));
            final avatarScale = 1.0 + (0.065 * beat);
            final ring1Scale = 1.0 + (0.34 * t);
            final ring1Opacity = (1.0 - t).clamp(0.0, 1.0) * 0.42;
            final t2 = (t + 0.5) % 1.0;
            final ring2Scale = 1.0 + (0.34 * t2);
            final ring2Opacity = (1.0 - t2).clamp(0.0, 1.0) * 0.30;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  key: const Key('call_voice_avatar_pulse'),
                  width: 156,
                  height: 156,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.scale(
                        scale: ring1Scale,
                        child: Container(
                          width: 112,
                          height: 112,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppTokens.badgeIceTint.withValues(alpha: ring1Opacity),
                              width: 2.2,
                            ),
                          ),
                        ),
                      ),
                      Transform.scale(
                        scale: ring2Scale,
                        child: Container(
                          width: 112,
                          height: 112,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppTokens.badgeIceTint.withValues(alpha: ring2Opacity),
                              width: 1.8,
                            ),
                          ),
                        ),
                      ),
                      Transform.scale(
                        scale: avatarScale,
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppTokens.badgeIceTint.withValues(alpha: 0.16),
                            border: Border.all(color: AppTokens.badgeIceTint.withValues(alpha: 0.5), width: 2),
                          ),
                          child: CommensysAvatar(
                            avatarData: s.peerAvatarData,
                            identityKey: s.peerUserId,
                            avatarColorHex: s.peerAvatarColor,
                            size: 96,
                            borderWidth: 2.5,
                            borderColor: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  normalizeVolunteerDisplayName(s.peerName),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                _buildStatusText(t),
                const SizedBox(height: 4),
                Text(
                  s.eventTitle,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Arial', color: AppTokens.cardBorderSoft, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
