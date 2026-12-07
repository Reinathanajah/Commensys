import 'package:flutter/material.dart';
/// Header displayed at the top of the outer map on Map Page:
/// - "There are X Events Nearby" in white Arial (not bold, not all caps)
/// - X is 25% larger than surrounding text, solid red (no glow), with static count-up animation
/// - Smaller white Arial subline below showing current official Indonesian address.
class MapNearbyHeader extends StatelessWidget {
  static const double kBaseFontSize = 16.0;
  static const double kCountFontSize = kBaseFontSize * 1.25;
  static const double kLocationFontSize = 12.5;
  static const Color kCountRedColor = Color(0xFFFF4D4F);
  final int eventCount;
  final String currentLocationAddress;
  final int refreshEpoch;
  const MapNearbyHeader({
    super.key,
    required this.eventCount,
    required this.currentLocationAddress,
    this.refreshEpoch = 0,
  });
  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Padding(
      key: const Key('map_nearby_events_header'),
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: TweenAnimationBuilder<double>(
              key: ValueKey<String>('nearby_count_${refreshEpoch}_$eventCount'),
              tween: Tween<double>(begin: 0.0, end: eventCount.toDouble()),
              duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 650),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) {
                final shownCount = value.round();
                return Row(
                  key: const Key('map_nearby_events_title'),
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    const Text(
                      'There are ',
                      key: Key('map_nearby_events_prefix'),
                      style: TextStyle(
                        fontFamily: 'Arial',
                        color: Colors.white,
                        fontSize: kBaseFontSize,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    Text(
                      '$shownCount',
                      key: const Key('map_nearby_events_count'),
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: kCountRedColor,
                        fontSize: kCountFontSize,
                        fontWeight: FontWeight.w400,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Text(
                      ' Events Nearby',
                      key: Key('map_nearby_events_suffix'),
                      style: TextStyle(
                        fontFamily: 'Arial',
                        color: Colors.white,
                        fontSize: kBaseFontSize,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 3),
          Text(
            currentLocationAddress,
            key: const Key('map_current_location_text'),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Arial',
              color: Colors.white,
              fontSize: kLocationFontSize,
              fontWeight: FontWeight.w400,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}
