import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/directory_member.dart';
import '../../services/profile_validation.dart';

class DirectoryFocusMapButton extends StatelessWidget {
  final VoidCallback onTap;
  const DirectoryFocusMapButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: const Color(0xFF0969DA), borderRadius: BorderRadius.circular(8)),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.center_focus_strong_rounded, size: 12, color: Colors.white),
            SizedBox(width: 4),
            Text('Fokus Peta', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

class DirectoryMemberContactChips extends StatelessWidget {
  final DirectoryMember member;
  const DirectoryMemberContactChips({super.key, required this.member});

  Future<void> _copyLink(BuildContext context, String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('Tautan kontak disalin: $url')),
    );
  }

  Widget _chip(String label, Color bg, Color fg, {VoidCallback? onTap}) {
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(label, style: TextStyle(color: fg, fontSize: 10, fontWeight: FontWeight.w700)),
    );
    if (onTap == null) return pill;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8), child: pill),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = member.phone ?? '';
    final waCheck = validateWhatsAppInput(phone);
    final rawWa = waCheck.normalized.replaceFirst('+', '');
    final waDigits = rawWa.startsWith('0') ? '62${rawWa.substring(1)}' : rawWa;
    final waUrl = phone.isNotEmpty && waCheck.valid && waDigits.isNotEmpty
        ? 'https://wa.me/$waDigits'
        : null;
    final igCheck = validateInstagramInput(member.instagram);
    final igUrl = member.instagram.isNotEmpty && igCheck.valid && igCheck.normalized.isNotEmpty
        ? 'https://instagram.com/${igCheck.normalized}'
        : null;

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        if (phone.isNotEmpty)
          _chip(
            'WA: $phone',
            const Color(0xFFDCFCE7),
            const Color(0xFF166534),
            onTap: waUrl != null ? () => _copyLink(context, waUrl) : null,
          ),
        if (member.instagram.isNotEmpty)
          _chip(
            'IG: @${member.instagram}',
            const Color(0xFFFDF2F8),
            const Color(0xFFBE185D),
            onTap: igUrl != null ? () => _copyLink(context, igUrl) : null,
          ),
        if (member.distanceM != null)
          _chip('${member.distanceM!.round()} m', const Color(0xFFEFF6FF), const Color(0xFF0969DA)),
      ],
    );
  }
}
