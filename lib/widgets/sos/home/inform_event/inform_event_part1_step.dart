import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import 'inform_event_buffer_controller.dart';
import 'inform_event_part1_tiles.dart';

const List<(String, IconData)> kInformEventCategories = [
  ('Medis', Icons.medical_services_rounded),
  ('Kebakaran', Icons.local_fire_department_rounded),
  ('Keamanan', Icons.shield_rounded),
  ('Fasilitas', Icons.construction_rounded),
  ('Kecelakaan', Icons.car_crash_rounded),
  ('Lainnya', Icons.crisis_alert_rounded),
];

/// Part 1 (Horizontal multi-column grid antisymmetric to vertical Register Form).
class InformEventPart1Step extends StatelessWidget {
  final InformEventBufferController controller;

  const InformEventPart1Step({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('inform_event_step_0'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Jenis kejadian apa yang ingin dilaporkan?',
          style: TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, fontSize: 18, fontWeight: FontWeight.w700, color: AppTokens.navyCanvasTop),
        ),
        const SizedBox(height: 4),
        const Text(
          'Pilih kategori dan saluran prioritas sebelum mengisi detail.',
          style: TextStyle(fontFamily: 'Arial', fontSize: 12.5, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: controller,
          builder: (_, __) {
            final emergency = controller.isEmergencySos;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = constraints.maxWidth >= 460 ? 3 : 2;
                    const gap = 8.0;
                    final tileWidth = (constraints.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final (label, icon) in kInformEventCategories)
                          InformCategoryTile(
                            width: tileWidth, label: label, icon: icon,
                            selected: controller.selectedCategory == label, emergency: emergency,
                            onTap: () => controller.selectCategory(label),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 168, maxWidth: 230),
                    child: InformPriorityOptionChip(
                      key: const Key('inform_mode_sos_btn'),
                      label: 'Darurat',
                      icon: Icons.warning_rounded,
                      selected: emergency,
                      fillColor: AppTokens.p1Fill,
                      onTap: () => controller.setEmergencySos(!emergency),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
