import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Light Civic crater search input for filtering community members.
class DirectorySearchBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  const DirectorySearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final hasFocus = focusNode.hasFocus;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF6F8FA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasFocus ? const Color(0xFF0969DA) : AppTokens.controlBorder,
          width: hasFocus ? 1.6 : 1.0,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          const Icon(Icons.search_rounded, size: 16, color: Color(0xFF475569)),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              key: const Key('directory_search_field'),
              controller: controller,
              focusNode: focusNode,
              style: const TextStyle(color: Color(0xFF1F2328), fontSize: 12),
              decoration: const InputDecoration(
                hintText: 'Cari warga, relawan, atau bio...',
                hintStyle: TextStyle(color: Color(0xFF475569), fontSize: 11.5),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 10),
              ),
              onChanged: onChanged,
            ),
          ),
          if (query.isNotEmpty)
            IconButton(
              onPressed: onClear,
              tooltip: 'Hapus pencarian',
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              icon: const Icon(Icons.close_rounded, size: 16, color: Color(0xFF475569)),
            ),
        ],
      ),
    );
  }
}
