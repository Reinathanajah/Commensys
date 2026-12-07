import 'package:flutter/material.dart';
import 'map_route_estimator.dart';
/// Bare white travel-mode icons placed at the bottom-right outside the map:
/// Walk (Orang Jalan kaki) - Car (Mobil) - Motorcycle (Motor).
/// Unselected icons share identical base size; tapped icon enlarges, tapping again untaps it.
class MapTravelModeBar extends StatelessWidget {
  static const double kUnselectedIconSize = 22.0;
  static const double kSelectedIconSize = 28.0;
  static const double kIconSpacing = 10.0;
  final String? selectedMode;
  final ValueChanged<String> onSelectMode;
  final VoidCallback? onOpenLocationFilter;
  final bool hasActiveLocationFilter;
  const MapTravelModeBar({
    super.key,
    this.selectedMode,
    required this.onSelectMode,
    this.onOpenLocationFilter,
    this.hasActiveLocationFilter = false,
  });

  Widget _searchFilterBtn() {
    return Semantics(
      button: true,
      label: hasActiveLocationFilter ? 'Filter lokasi aktif, ketuk untuk ubah' : 'Cari dan filter lokasi peta',
      child: IconButton(
        key: const Key('map_location_filter_search_btn'),
        tooltip: 'Filter lokasi peta',
        onPressed: onOpenLocationFilter,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          side: BorderSide.none,
          shape: const CircleBorder(),
        ),
        icon: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            const Icon(Icons.search_rounded, color: Colors.white, size: kUnselectedIconSize),
            if (hasActiveLocationFilter)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(color: Color(0xFFFF4D4F), shape: BoxShape.circle),
                ),
              ),
          ],
        ),
      ),
    );
  }
  Widget _modeIconBtn({
    required Key buttonKey,
    required String mode,
    required String label,
    required IconData icon,
    required String? normalizedActive,
  }) {
    final isSelected = normalizedActive == mode;
    final iconSize = isSelected ? kSelectedIconSize : kUnselectedIconSize;
    return Semantics(
      button: true,
      selected: isSelected,
      label: isSelected ? 'Mode rute $label aktif, ketuk lagi untuk tutup rute' : 'Mode rute $label',
      child: IconButton(
        key: buttonKey,
        tooltip: isSelected ? '$label (ketuk lagi untuk sembunyikan rute)' : label,
        onPressed: () => onSelectMode(mode),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          side: BorderSide.none,
          shape: const CircleBorder(),
        ),
        icon: Icon(
          icon,
          color: Colors.white,
          size: iconSize,
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    final normalizedActive = selectedMode == null ? null : normalizeMapTravelMode(selectedMode);
    return Row(
      key: const Key('map_travel_mode_bar'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (onOpenLocationFilter != null) ...[
          _searchFilterBtn(),
          const SizedBox(width: kIconSpacing),
        ],
        _modeIconBtn(
          buttonKey: const Key('map_mode_walk_btn'),
          mode: kMapTravelModeWalk,
          label: 'Jalan kaki',
          icon: Icons.directions_walk_rounded,
          normalizedActive: normalizedActive,
        ),
        const SizedBox(width: kIconSpacing),
        _modeIconBtn(
          buttonKey: const Key('map_mode_car_btn'),
          mode: kMapTravelModeCar,
          label: 'Mobil',
          icon: Icons.directions_car_filled_rounded,
          normalizedActive: normalizedActive,
        ),
        const SizedBox(width: kIconSpacing),
        _modeIconBtn(
          buttonKey: const Key('map_mode_motor_btn'),
          mode: kMapTravelModeMotor,
          label: 'Motor',
          icon: Icons.two_wheeler_rounded,
          normalizedActive: normalizedActive,
        ),
      ],
    );
  }
}
