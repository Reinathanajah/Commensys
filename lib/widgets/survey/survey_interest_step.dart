import 'package:flutter/material.dart';

import '../../screens/survey/in_app_survey_controller.dart';
import '../../theme/app_tokens.dart';
import '../profile/civic_profile_input_decoration.dart';

class SurveyInterestStepView extends StatelessWidget {
  final InAppSurveyController controller;
  final TextEditingController textController;

  const SurveyInterestStepView({
    super.key,
    required this.controller,
    required this.textController,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('survey_step_1'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Bantuan seperti apa yang paling Anda minati?',
          style: TextStyle(
            fontFamily: 'Arial',
            fontFamilyFallback: AppTokens.fontStack,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Ceritakan bidang bantuan darurat yang ingin Anda dukung.',
          style: TextStyle(fontFamily: 'Arial', fontSize: 13, color: Color(0xFFE2E8F0)),
        ),
        const SizedBox(height: 14),
        const Text(
          'Deskripsi Minat Bantuan',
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
          key: const Key('survey-interest-input'),
          controller: textController,
          minLines: 3,
          maxLines: 5,
          maxLength: 400,
          onChanged: controller.setInterestText,
          style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop),
          decoration: civicProfileInputDecoration('Contoh: Saya ingin membantu penanganan cedera atau kondisi medis mendesak').copyWith(
            fillColor: Colors.white,
            counterStyle: const TextStyle(
              fontFamily: 'Arial',
              fontFamilyFallback: AppTokens.fontStack,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFFCBD5E1),
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
