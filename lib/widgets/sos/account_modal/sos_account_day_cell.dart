import 'package:flutter/material.dart';

class SosAccountDayCell extends StatelessWidget {
  final int day;
  final bool isSelected;
  final bool isReport;
  final bool isRespond;
  final VoidCallback onTap;

  const SosAccountDayCell({
    super.key,
    required this.day,
    required this.isSelected,
    this.isReport = false,
    this.isRespond = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dotColor = isReport
        ? const Color(0xFFEF4444)
        : (isRespond ? const Color(0xFF10B981) : null);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF10B981).withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? const Color(0xFF10B981) : Colors.transparent,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '$day',
              style: TextStyle(
                color: isSelected ? const Color(0xFF34D399) : Colors.white,
                fontSize: 11.5,
                fontWeight: (isReport || isRespond || isSelected)
                    ? FontWeight.bold
                    : FontWeight.normal,
              ),
            ),
            if (dotColor != null)
              Container(
                margin: const EdgeInsets.only(top: 2),
                width: 4.5,
                height: 4.5,
                decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
              )
            else
              const SizedBox(height: 6.5),
          ],
        ),
      ),
    );
  }
}
