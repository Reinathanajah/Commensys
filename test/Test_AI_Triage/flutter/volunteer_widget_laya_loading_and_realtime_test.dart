import 'package:commencys/models/incident.dart';
import 'package:commencys/widgets/pipeline/laya_triage_status_box.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'LayaTriageStatusBox shows non-blocking loading buffer while pending and completed triage result once ready',
    (tester) async {
      final pendingIncident = Incident(
        id: 'inc-laya-1',
        title: 'Darurat Lift Fakultas',
        description: 'Penumpang terjebak di lantai 4.',
        category: 'facility',
        urgency: 'P2',
        status: 'broadcast',
        triageStatus: 'pending',
        latitude: -6.364,
        longitude: 106.828,
        locationName: 'Gedung Dekanat',
        createdAt: DateTime(2026, 11, 14, 10),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LayaTriageStatusBox(incident: pendingIncident),
          ),
        ),
      );

      expect(find.byKey(const Key('laya-triage-loading')), findsOneWidget);
      expect(find.textContaining('Memuat analisis Laya AI'), findsOneWidget);

      final completedIncident = pendingIncident.copyWith(
        triageStatus: 'completed',
        aiConfidence: 0.91,
        aiSuggestedUrgency: 'P1',
        aiRationale: 'Segera evakuasi lift dan kirim bantuan teknis.',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LayaTriageStatusBox(incident: completedIncident),
          ),
        ),
      );

      expect(find.byKey(const Key('laya-triage-loading')), findsNothing);
      expect(find.byKey(const Key('laya-triage-result')), findsOneWidget);
      expect(find.text('91%'), findsOneWidget);
      expect(find.textContaining('Segera evakuasi lift'), findsOneWidget);
    },
  );
}
