import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

class DirectoryOnlineChip extends StatelessWidget {
  final int onlineCount;
  final int totalCount;
  final bool onlineOnly;
  final VoidCallback onTap;

  const DirectoryOnlineChip({
    super.key, required this.onlineCount, required this.totalCount, required this.onlineOnly, required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true, selected: onlineOnly, label: 'Filter warga aktif',
      child: InkWell(
        key: const Key('directory_online_filter_chip'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            widthFactor: 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: onlineOnly ? const Color(0xFF1A7F37) : const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFF166534)),
              ),
              child: Text(
                '$onlineCount aktif / $totalCount',
                style: TextStyle(color: onlineOnly ? Colors.white : const Color(0xFF166534), fontSize: 10.5, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DirectoryRefreshButton extends StatelessWidget {
  final VoidCallback? onTap;
  const DirectoryRefreshButton({super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: 'Muat ulang direktori',
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      style: IconButton.styleFrom(
        backgroundColor: const Color(0xFFF6F8FA),
        side: const BorderSide(color: AppTokens.controlBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: const Icon(Icons.refresh_rounded, size: 16, color: Color(0xFF475569)),
    );
  }
}

class DirectoryFormSwitchButton extends StatelessWidget {
  final VoidCallback onTap;
  const DirectoryFormSwitchButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true, label: 'Buka formulir laporan',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Center(
            widthFactor: 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTokens.controlBorder),
              ),
              child: const Text('Form', style: TextStyle(color: Color(0xFF0969DA), fontSize: 10.5, fontWeight: FontWeight.w800)),
            ),
          ),
        ),
      ),
    );
  }
}
