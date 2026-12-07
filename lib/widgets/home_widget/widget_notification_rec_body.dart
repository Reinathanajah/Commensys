import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';
import '../../theme/app_tokens.dart';
import 'widget_live_elapsed_row.dart';
import 'widget_notification_style_resolver.dart';

/// Renders Recommended notification with bold blue header, Picture 2 metadata, colored App category & Laya triage %.
class WidgetNotificationRecBody extends StatelessWidget {
  final WidgetNotificationMessage message;
  final bool eventFinished;
  final DateTime Function()? nowProvider;
  final bool tickInTests;

  const WidgetNotificationRecBody({
    super.key,
    required this.message,
    this.eventFinished = false,
    this.nowProvider,
    this.tickInTests = false,
  });

  static const TextStyle _baseBlack = TextStyle(
    fontFamily: 'Arial', color: Colors.black, fontSize: 13, height: 1.35, fontWeight: FontWeight.w400,
  );
  static const TextStyle _boldBlack = TextStyle(
    fontFamily: 'Arial', color: Colors.black, fontSize: 13, height: 1.35, fontWeight: FontWeight.w700,
  );

  @override
  Widget build(BuildContext context) {
    final meta = message.recMeta!;
    final catDisplay = resolveAppCategoryDisplay(
      (meta.categoryLabel != null && meta.categoryLabel!.isNotEmpty) ? meta.categoryLabel! : meta.category,
      meta.triage,
    );
    final pctColor = resolveRecommendationPercentColor(meta.triage, meta.matchPercent);
    final pubText = meta.publishedNoWib.isNotEmpty
        ? meta.publishedNoWib
        : formatPublishedNoWib(meta.publishedAt, tzOffsetMinutes: message.tzOffsetMinutes);

    return Column(
      key: Key('widget_rec_template_${message.incidentId}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Recommended',
          style: _boldBlack.copyWith(color: AppTokens.royalBlueAccent),
        ),
        const SizedBox(height: 6),
        _metaRow('Nama', meta.eventTitle),
        _metaRow('Waktu Terbit', pubText),
        WidgetLiveElapsedRow(
          key: Key('widget_rec_elapsed_${message.incidentId}'),
          publishedAtIso: meta.publishedAt,
          fallbackSeconds: meta.elapsedSeconds,
          fallbackText: meta.elapsedText,
          status: meta.lastProcess,
          forceFrozen: eventFinished,
          nowProvider: nowProvider,
          tickInTests: tickInTests,
        ),
        _metaRow('Proses Terakhir', resolveAppStatusDisplay(meta.lastProcess).label),
        const SizedBox(height: 5),
        Text(
          catDisplay.label,
          style: _boldBlack.copyWith(color: catDisplay.color, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          '${meta.matchPercent}%',
          style: _boldBlack.copyWith(color: pctColor, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }

  Widget _metaRow(String keyLabel, String value) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text.rich(
          TextSpan(
            style: _baseBlack.copyWith(fontSize: 12.2, height: 1.32),
            children: [
              TextSpan(text: '$keyLabel : ', style: _boldBlack.copyWith(fontSize: 12.2, height: 1.32)),
              TextSpan(text: value),
            ],
          ),
        ),
      );
}
