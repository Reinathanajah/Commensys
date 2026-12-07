import 'package:flutter/material.dart';

import '../../../screens/survey/survey_validation_helper.dart';
import '../../../theme/app_tokens.dart';
import '../beveled_interest_chips.dart';
import '../civic_profile_input_decoration.dart';

/// Editable `Minat / Deskripsi` field for Edit Profile (Profesi stays immutable from Survey).
class ProfileProfessionInterestFields extends StatelessWidget {
  final TextEditingController interestController;
  final String immutableProfession;
  final VoidCallback onFieldChanged;

  const ProfileProfessionInterestFields({
    super.key,
    required this.interestController,
    this.immutableProfession = '',
    required this.onFieldChanged,
  });

  static const _label = TextStyle(color: AppTokens.navyCanvasTop, fontSize: 12, fontWeight: FontWeight.w700);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Minat / Deskripsi', maxLines: 2, overflow: TextOverflow.ellipsis, style: _label),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: interestController,
              builder: (_, val, __) => Text(
                '${val.text.length}/400',
                style: const TextStyle(color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        TextField(
          key: const Key('edit_profile_interest'),
          controller: interestController,
          maxLength: 400,
          maxLines: 2,
          style: const TextStyle(color: AppTokens.navyCanvasTop, fontSize: 12.5),
          decoration: civicProfileInputDecoration('Bidang bantuan yang diminati atau deskripsi singkat').copyWith(counterText: ''),
          onChanged: (_) => onFieldChanged(),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: interestController,
          builder: (_, val, __) {
            final labels = detectLocalSurveyLabels(immutableProfession, val.text);
            if (labels.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: BeveledInterestChips(items: labels),
            );
          },
        ),
      ],
    );
  }
}
