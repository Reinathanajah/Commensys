import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';

class BorderlessWhiteDropdown extends StatelessWidget {
  final Key? fieldKey;
  final String label;
  final String value;
  final String placeholder;
  final List<(String id, String name)> options;
  final bool disabled;
  final bool requiredField;
  final VoidCallback? onClear;
  final ValueChanged<String> onChanged;

  const BorderlessWhiteDropdown({
    super.key,
    this.fieldKey,
    required this.label,
    required this.value,
    required this.placeholder,
    required this.options,
    required this.onChanged,
    this.disabled = false,
    this.requiredField = false,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final hasValue = !disabled && value.isNotEmpty;
    final items = <DropdownMenuItem<String>>[
      DropdownMenuItem<String>(
        value: '',
        child: Text(placeholder, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13)),
      ),
      for (final opt in options)
        DropdownMenuItem<String>(
          value: opt.$1,
          child: Text(opt.$2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13)),
        ),
    ];
    final validVal = items.any((i) => i.value == value) ? value : '';
    return Opacity(
      opacity: disabled ? 0.38 : 1.0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (requiredField)
                      const Padding(
                        padding: EdgeInsets.only(left: 2),
                        child: Text('*', style: TextStyle(color: Color(0xFFFF4D4F), fontSize: 13, fontWeight: FontWeight.w800)),
                      ),
                  ],
                ),
              ),
              if (hasValue && onClear != null)
                InkWell(
                  onTap: onClear,
                  borderRadius: BorderRadius.circular(12),
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(Icons.close_rounded, color: Colors.white70, size: 15),
                  ),
                ),
            ],
          ),
          DropdownButtonHideUnderline(
            child: Container(
              decoration: BoxDecoration(
                border: hasValue
                    ? null
                    : const Border(bottom: BorderSide(color: Color(0x55FFFFFF), width: 1)),
              ),
              child: DropdownButton<String>(
                key: fieldKey,
                value: disabled ? '' : validVal,
                isExpanded: true,
                isDense: true,
                dropdownColor: AppTokens.navyCanvasTop,
                icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 18),
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w400),
                items: items,
                onChanged: disabled ? null : (v) => onChanged(v ?? ''),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class BorderlessWhiteAutoLocate extends StatelessWidget {
  final bool checked;
  final bool disabled;
  final bool locating;
  final VoidCallback onTap;

  const BorderlessWhiteAutoLocate({
    super.key,
    required this.checked,
    required this.disabled,
    required this.locating,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.38 : 1.0,
      child: InkWell(
        key: const Key('map_filter_autolocate_btn'),
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: checked ? const Color(0xFF2563EB) : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: checked ? const Color(0xFF60A5FA) : Colors.white, width: 1.6),
                ),
                child: checked ? const Icon(Icons.check_rounded, size: 13, color: Colors.white) : null,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  locating ? 'Mendeteksi...' : 'Auto-Locate',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

