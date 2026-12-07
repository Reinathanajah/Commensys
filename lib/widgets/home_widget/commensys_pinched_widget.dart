import 'package:flutter/material.dart';

import 'pinched_pipe_shape.dart';

/// Real Commensys Home Widget: borderless deep-navy pinched pipe housing two equal white-bordered circles.
class CommensysPinchedWidget extends StatelessWidget {
  final bool hasUnreadNotification;
  final VoidCallback onNotificationTap;
  final VoidCallback onQuickSosTap;
  final double width;
  final double height;

  const CommensysPinchedWidget({
    super.key,
    required this.hasUnreadNotification,
    required this.onNotificationTap,
    required this.onQuickSosTap,
    this.width = 180,
    this.height = 78,
  });

  @override
  Widget build(BuildContext context) {
    const double circleDiameter = 48.0;
    const double iconSize = 22.0;

    return SizedBox(
      key: const Key('commensys_pinched_widget'),
      width: width,
      height: height,
      child: ClipPath(
        clipper: const PinchedPipeClipper(),
        child: CustomPaint(
          painter: const PinchedPipePainter(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _PinchedWidgetCircleButton(
                  buttonKey: const Key('widget_notification_circle_btn'),
                  semanticLabel: hasUnreadNotification ? 'Notifikasi baru Commensys' : 'Notifikasi Commensys',
                  tooltip: 'Notifikasi',
                  diameter: circleDiameter,
                  fillColor: const Color(0xFF10326E),
                  onPressed: onNotificationTap,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      const Icon(Icons.mail_rounded, color: Colors.white, size: iconSize),
                      if (hasUnreadNotification)
                        Positioned(
                          top: -3,
                          right: -4,
                          child: Container(
                            key: const Key('widget_envelope_red_dot'),
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: const Color(0xFFEF4444),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.3),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                _PinchedWidgetCircleButton(
                  buttonKey: const Key('widget_quick_sos_circle_btn'),
                  semanticLabel: 'SOS Darurat (P1)',
                  tooltip: 'SOS Darurat (P1)',
                  diameter: circleDiameter,
                  fillColor: const Color(0xFFDC2626),
                  onPressed: onQuickSosTap,
                  child: const Icon(Icons.sensors_rounded, color: Colors.white, size: iconSize),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PinchedWidgetCircleButton extends StatelessWidget {
  final Key buttonKey;
  final String semanticLabel;
  final String tooltip;
  final double diameter;
  final Color fillColor;
  final VoidCallback onPressed;
  final Widget child;

  const _PinchedWidgetCircleButton({
    required this.buttonKey,
    required this.semanticLabel,
    required this.tooltip,
    required this.diameter,
    required this.fillColor,
    required this.onPressed,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: fillColor,
          shape: const CircleBorder(
            side: BorderSide(color: Colors.white, width: 2.5),
          ),
          child: InkWell(
            key: buttonKey,
            onTap: onPressed,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: diameter,
              height: diameter,
              child: Center(child: child),
            ),
          ),
        ),
      ),
    );
  }
}
