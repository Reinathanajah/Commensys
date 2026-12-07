import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Quick backend base URL preset chips for Desktop/Web and Android Emulator development.
class BackendPresetChips extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String>? onSelected;

  const BackendPresetChips({super.key, required this.controller, this.onSelected});

  Widget _chip(String label, String url) {
    return ActionChip(
      backgroundColor: AppTokens.surfaceIceTint,
      side: const BorderSide(color: AppTokens.cardBorderSoft),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      label: Text(label, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.royalBlueAccent, fontSize: 11.5, fontWeight: FontWeight.w700)),
      onPressed: () {
        controller.text = url;
        onSelected?.call(controller.text);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        _chip('Web/Desktop (127.0.0.1)', 'http://127.0.0.1:8000'),
        _chip('Emulator Android (10.0.2.2)', 'http://10.0.2.2:8000'),
      ],
    );
  }
}
