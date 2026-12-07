import 'package:flutter/material.dart';

class AlertsFilterBar extends StatelessWidget {
  final String selectedFilter;
  final bool isVolunteer;
  final bool pressingResolved;
  final GlobalKey? resolvedPillKey;
  final ValueChanged<String> onSelect;

  const AlertsFilterBar({
    super.key,
    required this.selectedFilter,
    required this.isVolunteer,
    this.pressingResolved = false,
    this.resolvedPillKey,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final chips = <(String, String)>[
      ('all', 'Semua'),
      ('active', 'Aktif'),
      ('mine', 'Tiket Saya'),
      ('accepted', 'Ditangani'),
      ('resolved', 'Selesai'),
      if (isVolunteer) ('tasks', 'Tugas Saya'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          for (final chip in chips)
            Padding(
              key: chip.$1 == 'resolved' ? resolvedPillKey : null,
              padding: const EdgeInsets.only(right: 8),
              child: _TactileFilterPill(
                key: Key('alerts_filter_pill_${chip.$1}'),
                label: chip.$2,
                selected: selectedFilter == chip.$1,
                pressing: chip.$1 == 'resolved' && pressingResolved,
                onTap: () => onSelect(chip.$1),
              ),
            ),
        ],
      ),
    );
  }
}

class _TactileFilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final bool pressing;
  final VoidCallback onTap;

  const _TactileFilterPill({
    super.key,
    required this.label,
    required this.selected,
    this.pressing = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final dur = disabled ? Duration.zero : const Duration(milliseconds: 160);
    final bg = selected ? Colors.black : Colors.white;
    final fg = selected ? Colors.white : Colors.black;
    final borderColor = selected ? Colors.white : Colors.black;
    return Semantics(
      button: true,
      selected: selected,
      child: AnimatedScale(
        scale: pressing ? 0.90 : 1.0,
        duration: disabled ? Duration.zero : const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: dur,
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 44),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: borderColor, width: 1.4),
          ),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(fontFamily: 'Arial', color: fg, fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
