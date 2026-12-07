import 'package:flutter/material.dart';

import 'lapis_legit_stripes.dart';

class _LapisLegendEntry {
  final String key;
  final String label;
  const _LapisLegendEntry(this.key, this.label);
}

const List<_LapisLegendEntry> _leftColumnEntries = [
  _LapisLegendEntry('darurat', 'Darurat'),
  _LapisLegendEntry('moderate', 'Moderate'),
  _LapisLegendEntry('normal', 'Normal'),
  _LapisLegendEntry('lainnya', 'Lainnya'),
];

const List<_LapisLegendEntry?> _rightColumnEntries = [
  _LapisLegendEntry('recommended', 'Recommended'),
  _LapisLegendEntry('accepted', 'Ditangani'),
  _LapisLegendEntry('resolved', 'Selesai'),
  null,
];

class AlertsLapisLegitLegend extends StatelessWidget {
  const AlertsLapisLegitLegend({super.key});

  Widget _buildLegendItem(_LapisLegendEntry? item) {
    if (item == null) return const SizedBox(height: 18);
    return SizedBox(
      height: 18,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            key: Key('alerts_lapis_legend_swatch_${item.key}'),
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: resolveLapisStripeColor(item.key),
              borderRadius: BorderRadius.circular(2),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.72),
                width: 0.8,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: 'Arial',
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const Key('alerts_lapis_legit_legend'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < 4; row++) ...[
            if (row > 0) const SizedBox(height: 6),
            Row(
              children: [
                Expanded(child: _buildLegendItem(_leftColumnEntries[row])),
                const SizedBox(width: 12),
                Expanded(child: _buildLegendItem(_rightColumnEntries[row])),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
