import 'package:flutter/material.dart';

import 'category/quick_category_chip.dart';

/// Commensys 2D Light Civic Emergency Category Selector with crisp asset icons.
class QuickCategorySelector extends StatelessWidget {
  final String? selectedCategory;
  final ValueChanged<String?> onCategoryChanged;

  const QuickCategorySelector({
    super.key,
    required this.selectedCategory,
    required this.onCategoryChanged,
  });

  static final List<Map<String, dynamic>> categories = kEmergencyCategories
      .map((c) => {'id': c.id, 'short': c.short, 'asset': c.asset, 'icon': c.icon, 'accent': c.accent, 'tint': c.tint})
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F3F5),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD0D7DE), width: 1.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              selectedCategory ?? 'Kategori Darurat',
              style: TextStyle(
                color: selectedCategory != null
                    ? const Color(0xFFB42318)
                    : const Color(0xFF1F2328),
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.3,
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: kEmergencyCategories.map((spec) {
              final isSelected = selectedCategory == spec.id;
              return QuickCategoryChip(
                spec: spec,
                isSelected: isSelected,
                onTap: () => onCategoryChanged(isSelected ? null : spec.id),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
