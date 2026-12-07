import 'package:flutter/material.dart';

typedef EtaUnitSegment = ({int value, String unit});

/// Formats route ETA into largest Indonesian units: `h` (hari), `j` (jam), `m` (menit).
List<EtaUnitSegment> formatIndonesianEtaSegments(double? etaS) {
  final totalMins = (etaS == null || !etaS.isFinite || etaS <= 0)
      ? 1
      : (etaS / 60.0).ceil().clamp(1, 999999);
  final days = totalMins ~/ (24 * 60);
  final remAfterDays = totalMins % (24 * 60);
  final hours = remAfterDays ~/ 60;
  final mins = remAfterDays % 60;
  if (days > 0) {
    return <EtaUnitSegment>[
      (value: days, unit: 'h'),
      if (hours > 0) (value: hours, unit: 'j'),
    ];
  }
  if (hours > 0) {
    return <EtaUnitSegment>[
      (value: hours, unit: 'j'),
      if (mins > 0) (value: mins, unit: 'm'),
    ];
  }
  return <EtaUnitSegment>[(value: mins, unit: 'm')];
}

/// Resolves AA-contrast foreground colors strictly for ETA numeric digits (zero glow).
Color resolveMapEtaNumberColor(double? etaS) {
  final mins = (etaS == null || !etaS.isFinite || etaS <= 0) ? 1 : (etaS / 60.0).ceil();
  if (mins < 25) return MapEtaDisplay.kFastGreen;
  if (mins < 75) return MapEtaDisplay.kMediumOrange;
  return MapEtaDisplay.kSlowRed;
}

/// Bottom-left outer Map ETA readout: 2x enlarged bold colorized numbers + bold white h/j/m units.
class MapEtaDisplay extends StatelessWidget {
  static const double kUnitFontSize = 28.0;
  static const double kNumberFontSize = 48.0;
  static const Color kFastGreen = Color(0xFF86EFAC);
  static const Color kMediumOrange = Color(0xFFFFA94D);
  static const Color kSlowRed = Color(0xFFFF9494);

  final double? etaS;
  final bool estimateOnly;

  const MapEtaDisplay({super.key, required this.etaS, this.estimateOnly = false});

  @override
  Widget build(BuildContext context) {
    final segments = formatIndonesianEtaSegments(etaS);
    final numColor = resolveMapEtaNumberColor(etaS);
    final semanticLabel = segments.map((s) => '${s.value}${s.unit}').join(' ');

    return Semantics(
      label: estimateOnly ? 'Perkiraan waktu tempuh garis lurus $semanticLabel' : 'Estimasi waktu tempuh $semanticLabel',
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text.rich(
                key: const Key('map_eta_display'),
                maxLines: 1,
                softWrap: false,
                TextSpan(
                  children: [
                    for (int i = 0; i < segments.length; i++) ...[
                      if (i > 0)
                        const TextSpan(
                          text: ' ',
                          style: TextStyle(fontFamily: 'Arial', fontSize: kUnitFontSize, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      TextSpan(
                        text: '${segments[i].value}',
                        style: TextStyle(fontFamily: 'Arial', fontSize: kNumberFontSize, fontWeight: FontWeight.w800, color: numColor, height: 1.0),
                      ),
                      TextSpan(
                        text: segments[i].unit,
                        style: const TextStyle(fontFamily: 'Arial', fontSize: kUnitFontSize, fontWeight: FontWeight.w800, color: Colors.white, height: 1.0),
                      ),
                    ],
                  ],
                ),
              ),
              if (estimateOnly)
                const Text(
                  'Perkiraan garis lurus (OSRM offline)',
                  key: Key('map_eta_estimate_label'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Arial', fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFFE2E8F0)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
