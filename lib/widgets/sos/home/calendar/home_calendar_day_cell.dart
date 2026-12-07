import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';

class HomeCalendarDayCell extends StatelessWidget {
  final int day;
  final String dateKey;
  final bool selected, isToday, hasRequest, hasVolunteer, disableAnim;
  final VoidCallback onTap;

  const HomeCalendarDayCell({
    super.key,
    required this.day,
    required this.dateKey,
    required this.selected,
    required this.isToday,
    required this.hasRequest,
    required this.hasVolunteer,
    required this.disableAnim,
    required this.onTap,
  });

  Widget _underlineBar(Key barKey, Color color, double width) => Container(
    key: barKey,
    width: width,
    height: 2.5,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
  );

  @override
  Widget build(BuildContext context) {
    final textColor = isToday
        ? Colors.black
        : (selected ? AppTokens.royalBlueAccent : AppTokens.navyCanvasTop);
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: 'Tanggal $day${hasRequest ? ', ada laporan' : ''}${hasVolunteer ? ', ada aksi relawan' : ''}',
        child: InkWell(
          key: Key('home_calendar_day_$dateKey'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 46,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    '$day',
                    style: TextStyle(
                      fontFamily: 'Arial',
                      fontSize: 13,
                      color: textColor,
                      fontWeight: (selected || isToday || hasRequest || hasVolunteer) ? FontWeight.w700 : FontWeight.w400,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (hasRequest || hasVolunteer)
                  Positioned(
                    bottom: 4,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasRequest) _underlineBar(Key('home_calendar_req_underline_$dateKey'), const Color(0xFFDC2626), hasVolunteer ? 10 : 22),
                        if (hasRequest && hasVolunteer) const SizedBox(width: 2),
                        if (hasVolunteer) _underlineBar(Key('home_calendar_vol_underline_$dateKey'), const Color(0xFF16A34A), hasRequest ? 10 : 22),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CalendarLegendSquare extends StatelessWidget {
  final Color color;
  final String label;
  const CalendarLegendSquare({super.key, required this.color, required this.label});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 9, height: 9, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
      const SizedBox(width: 7),
      Text(label, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF334155), fontSize: 11.5, fontWeight: FontWeight.w400)),
    ],
  );
}
