import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';

class HomeStatSubcard extends StatelessWidget {
  final String title, countLabel, resolvedCountLabel;
  final IconData icon;
  final Color resolvedColor;

  const HomeStatSubcard({
    super.key,
    required this.title,
    required this.countLabel,
    required this.resolvedCountLabel,
    required this.icon,
    this.resolvedColor = AppTokens.navyCanvasTop,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTokens.cardBorderSoft, width: 1.3),
        boxShadow: const [BoxShadow(color: AppTokens.navyCanvasMid, offset: Offset(0, 2.5))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 6),
              Icon(icon, size: 22, color: AppTokens.royalBlueAccent),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            countLabel,
            style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 28, fontWeight: FontWeight.w800, height: 1.05, fontFeatures: [FontFeature.tabularFigures()]),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                resolvedCountLabel,
                style: TextStyle(fontFamily: 'Arial', color: resolvedColor, fontSize: 20, fontWeight: FontWeight.w800, height: 1.05, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(width: 5),
              const Flexible(
                child: Text(
                  'Selesai',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
