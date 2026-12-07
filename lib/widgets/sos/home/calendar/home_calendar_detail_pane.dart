import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import '../home_dashed_box.dart';
import 'home_calendar_models.dart';
import 'home_calendar_ticket_card.dart';

class HomeCalendarDetailPane extends StatelessWidget {
  final String selectedDateKey;
  final HomeCalendarData data;
  final VoidCallback? onRetry;
  final ValueChanged<HomeCalendarItem>? onItemTap;

  const HomeCalendarDetailPane({
    super.key,
    required this.selectedDateKey,
    required this.data,
    this.onRetry,
    this.onItemTap,
  });

  @override
  Widget build(BuildContext context) {
    final items = data.daysByDate[selectedDateKey]?.items ?? const <HomeCalendarItem>[];
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          formatCalendarDisplayDate(selectedDateKey),
          key: const Key('home_calendar_selected_date_label'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 14.5, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        AnimatedSwitcher(
          duration: disableAnim ? Duration.zero : const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0.05, 0), end: Offset.zero).animate(anim),
              child: child,
            ),
          ),
          child: KeyedSubtree(
            key: ValueKey<String>('$selectedDateKey:${items.length}:${data.isLoading}:${data.errorMessage ?? ""}'),
            child: _buildBody(items),
          ),
        ),
      ],
    );
  }

  Widget _buildBody(List<HomeCalendarItem> items) {
    if (data.isLoading && data.daysByDate.isEmpty && items.isEmpty) {
      return Semantics(
        liveRegion: true,
        container: true,
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Row(
            children: [
              SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppTokens.royalBlueAccent)),
              SizedBox(width: 10),
              Expanded(child: Text('Memuat riwayat 1 tahun...', style: TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12))),
            ],
          ),
        ),
      );
    }
    if (data.errorMessage != null && items.isEmpty && data.daysByDate.isEmpty) {
      return Semantics(
        liveRegion: true,
        container: true,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFFCA5A5))),
          child: Row(
            children: [
              Expanded(child: Text(data.errorMessage!, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.p1Text, fontSize: 12, fontWeight: FontWeight.w600))),
              if (onRetry != null) TextButton(onPressed: onRetry, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Coba lagi', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700))),
            ],
          ),
        ),
      );
    }
    if (items.isEmpty) {
      return const HomeDashedBox(
        key: Key('home_calendar_empty_dashed_box'),
        borderColor: Color(0xFF94A3B8),
        fillColor: Colors.white,
        radius: 14,
        strokeWidth: 1.4,
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            'Tidak ada aktivitas tiket pada tanggal ini.',
            style: TextStyle(fontFamily: 'Arial', color: Color(0xFF334155), fontSize: 12.5, fontWeight: FontWeight.w400),
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: items
          .map((item) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: HomeCalendarTicketCard(item: item, onTap: onItemTap == null ? null : () => onItemTap!(item)),
              ))
          .toList(),
    );
  }
}
