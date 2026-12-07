import 'package:flutter/material.dart';

import '../../screens/survey/in_app_survey_controller.dart';
import '../../theme/app_tokens.dart';
import '../profile/civic_profile_input_decoration.dart';
import 'survey_option_row.dart';

IconData _iconForProfession(String label) {
  final lower = label.toLowerCase();
  if (lower.contains('dokter')) return Icons.medical_services_rounded;
  if (lower.contains('perawat') || lower.contains('medis')) return Icons.local_hospital_rounded;
  if (lower.contains('pemadam') || lower.contains('sar')) return Icons.local_fire_department_rounded;
  if (lower.contains('teknisi') || lower.contains('listrik')) return Icons.engineering_rounded;
  if (lower.contains('keamanan') || lower.contains('satpam')) return Icons.shield_rounded;
  if (lower.contains('psikolog') || lower.contains('konselor')) return Icons.psychology_rounded;
  return Icons.volunteer_activism_rounded;
}

class SurveyProfessionStepView extends StatelessWidget {
  final InAppSurveyController controller;
  final TextEditingController textController;

  const SurveyProfessionStepView({
    super.key,
    required this.controller,
    required this.textController,
  });

  @override
  Widget build(BuildContext context) {
    final items = controller.suggestedProfessions;
    return Column(
      key: const ValueKey('survey_step_0'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Apa profesi Anda saat ini?',
          style: TextStyle(
            fontFamily: 'Arial',
            fontFamilyFallback: AppTokens.fontStack,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Pilih profesi agar laporan selaras langsung direkomendasikan.',
          style: TextStyle(fontFamily: 'Arial', fontSize: 13, color: Color(0xFFE2E8F0)),
        ),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: controller,
          builder: (_, __) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < items.length; i++)
                SurveyOptionRow(
                  key: ValueKey<String>('survey_opt_${items[i]}'),
                  label: items[i],
                  icon: _iconForProfession(items[i]),
                  selected: controller.profession.trim().toLowerCase() == items[i].toLowerCase(),
                  isFirst: i == 0,
                  isLast: i == items.length - 1,
                  onTap: () {
                    textController.text = items[i];
                    controller.selectProfession(items[i]);
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Atau tulis profesi lainnya',
          style: TextStyle(
            fontFamily: 'Arial',
            fontFamilyFallback: AppTokens.fontStack,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFFE2E8F0),
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('survey-profession-input'),
          controller: textController,
          maxLength: 80,
          textInputAction: TextInputAction.done,
          onChanged: controller.selectProfession,
          style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop),
          decoration: civicProfileInputDecoration('Contoh: Bidan, Fisioterapis, Pawang Satwa').copyWith(
            fillColor: Colors.white,
            counterText: '',
          ),
        ),
      ],
    );
  }
}
