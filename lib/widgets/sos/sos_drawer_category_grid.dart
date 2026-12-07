import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

class SosDrawerCategoryGrid extends StatelessWidget {
  final String selectedCategory;
  final ValueChanged<String> onCategoryChanged;

  const SosDrawerCategoryGrid({
    super.key,
    required this.selectedCategory,
    required this.onCategoryChanged,
  });

  @override
  Widget build(BuildContext context) {
    final dur = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? Duration.zero : const Duration(milliseconds: 160);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Kategori Kejadian',
          style: TextStyle(color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(child: _buildChip('Medis', dur)),
            const SizedBox(width: 8),
            Expanded(child: _buildChip('Kebakaran', dur)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: _buildChip('Keamanan', dur)),
            const SizedBox(width: 8),
            Expanded(child: _buildChip('Fasilitas', dur)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: _buildChip('Kecelakaan', dur)),
            const SizedBox(width: 8),
            Expanded(child: _buildChip('Lainnya', dur)),
          ],
        ),
      ],
    );
  }

  Widget _buildChip(String cat, Duration dur) {
    final isSelected = selectedCategory == cat;
    return Semantics(
      button: true,
      selected: isSelected,
      label: cat,
      child: AnimatedContainer(
        duration: dur,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFFEF2F2) : const Color(0xFFF6F8FA),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? const Color(0xFFDC2626) : AppTokens.controlBorder,
            width: 1.5,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onCategoryChanged(cat),
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 12, height: 12,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: isSelected ? const Color(0xFFDC2626) : AppTokens.controlBorder, width: 1.5),
                        color: isSelected ? const Color(0xFFDC2626) : Colors.transparent,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        cat, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: isSelected ? const Color(0xFFB42318) : const Color(0xFF1F2328), fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
