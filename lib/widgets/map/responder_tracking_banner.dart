import 'package:flutter/material.dart';

import '../../services/location/responder_tracker_controller.dart';

/// Compact live telemetry banner shown on Reporter's MapScreen when responder is en route.
class ResponderTrackingBanner extends StatelessWidget {
  final ResponderTrackerController tracker;

  const ResponderTrackingBanner({super.key, required this.tracker});

  @override
  Widget build(BuildContext context) {
    final snap = tracker.snapshot;
    if (snap == null || !snap.assigned) return const SizedBox.shrink();
    final dist = snap.distanceM;
    final etaMin = snap.etaS != null ? (snap.etaS! / 60.0).ceil().clamp(1, 999) : null;
    final extraCount = snap.responders.length > 1 ? ' (+${snap.responders.length - 1} lainnya)' : '';
    final statusText = snap.arrived
        ? '${snap.responderName ?? "Relawan"} sudah tiba di lokasi$extraCount'
        : '${snap.responderName ?? "Relawan"} sedang menuju lokasi$extraCount'
            '${dist != null ? " (${dist.round()} m" : ""}'
            '${etaMin != null ? (dist != null ? ", sekitar $etaMin mnt)" : " (sekitar $etaMin mnt)") : (dist != null ? ")" : "")}';

    final showEstimate = snap.estimateOnly && !snap.arrived;
    return Positioned(
      left: 12,
      right: 12,
      top: 56,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: snap.arrived ? const Color(0xFF065F46) : const Color(0xFF0A1938),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFBFDBFE), width: 1.2),
          boxShadow: const [BoxShadow(color: Color(0xFF0E295E), offset: Offset(0, 3))],
        ),
        child: Row(
          children: [
            Icon(
              snap.arrived ? Icons.verified_rounded : Icons.directions_run_rounded,
              color: snap.arrived ? const Color(0xFF34D399) : const Color(0xFF38BDF8),
              size: 19,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    statusText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  if (snap.isSimulated || showEstimate)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        children: [
                          if (snap.isSimulated)
                            const Text(
                              'Simulasi QA',
                              key: Key('responder_banner_simulated_tag'),
                              style: TextStyle(fontFamily: 'Arial', color: Color(0xFFFDE68A), fontSize: 10.5, fontWeight: FontWeight.w700),
                            ),
                          if (showEstimate)
                            const Text(
                              'Perkiraan garis lurus (OSRM offline)',
                              key: Key('responder_banner_estimate_tag'),
                              style: TextStyle(fontFamily: 'Arial', color: Color(0xFFE2E8F0), fontSize: 10.5, fontWeight: FontWeight.w600),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
