import 'package:flutter/material.dart';

import 'sos_account_day_cell.dart';
import 'sos_account_stats.dart';

class SosAccountCalendarBox extends StatelessWidget {
  final int calendarYear;
  final int calendarMonth; // 0-based (0 = Januari, 11 = Desember)
  final String? selectedDateKey;
  final Map<String, AccountDayActivity> activityByDate;
  final void Function(int year, int month) onMonthChanged;
  final void Function(String dateKey, String detail) onDateSelected;

  const SosAccountCalendarBox({
    super.key,
    required this.calendarYear,
    required this.calendarMonth,
    required this.selectedDateKey,
    this.activityByDate = const {},
    required this.onMonthChanged,
    required this.onDateSelected,
  });

  void _stepMonth(int delta) {
    var nextMonth = calendarMonth + delta;
    var nextYear = calendarYear;
    if (nextMonth < 0) {
      nextMonth = 11;
      nextYear -= 1;
    } else if (nextMonth > 11) {
      nextMonth = 0;
      nextYear += 1;
    }
    onMonthChanged(nextYear, nextMonth);
  }

  @override
  Widget build(BuildContext context) {
    final monthOneBased = calendarMonth + 1;
    final daysInMonth = DateUtils.getDaysInMonth(calendarYear, monthOneBased);
    final leadingBlanks = DateTime(calendarYear, monthOneBased, 1).weekday % 7;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0A101C).withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                key: const Key('account_calendar_prev_month'),
                icon: const Icon(Icons.chevron_left, color: Colors.white60, size: 20),
                onPressed: () => _stepMonth(-1),
              ),
              Text(
                '${indonesianMonths[calendarMonth]} $calendarYear',
                style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
              IconButton(
                key: const Key('account_calendar_next_month'),
                icon: const Icon(Icons.chevron_right, color: Colors.white60, size: 20),
                onPressed: () => _stepMonth(1),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Divider(color: Colors.white12, height: 1),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: ['S', 'M', 'T', 'W', 'T', 'F', 'S']
                .map((d) => Text(d, style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)))
                .toList(),
          ),
          const SizedBox(height: 6),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: leadingBlanks + daysInMonth,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 3,
              crossAxisSpacing: 3,
            ),
            itemBuilder: (context, index) {
              if (index < leadingBlanks) return const SizedBox.shrink();
              final day = index - leadingBlanks + 1;
              final dateKey =
                  '$calendarYear-${monthOneBased.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
              final activity = activityByDate[dateKey];
              final detail = (activity != null && activity.entries.isNotEmpty)
                  ? activity.entries.join('\n')
                  : 'Tidak ada laporan pada tanggal ini.';
              return SosAccountDayCell(
                day: day,
                isSelected: selectedDateKey == dateKey,
                isReport: activity?.hasReport ?? false,
                isRespond: activity?.hasRespond ?? false,
                onTap: () => onDateSelected(dateKey, detail),
              );
            },
          ),
        ],
      ),
    );
  }
}
