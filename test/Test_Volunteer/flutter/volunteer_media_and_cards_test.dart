import 'package:commencys/widgets/receipt/evidence_photo_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'showEvidencePhotoModal opens centered frameless photo with 25% darkened barrier and outer-top-right X without outer box',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showEvidencePhotoModal(
                  ctx,
                  photoUrl: 'assets/images/logo.png',
                  title: 'Kebakaran Gedung B',
                ),
                child: const Text('Buka Foto'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Foto'));
      await tester.pumpAndSettle();

      expect(find.text('Kebakaran Gedung B'), findsNothing);
      final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
      expect(barrier.color, const Color(0x40000000));

      final closeBtn = find.byKey(const Key('evidence_photo_close_btn'));
      expect(closeBtn, findsOneWidget);
      final viewerRect = tester.getRect(find.byType(InteractiveViewer));
      final closeRect = tester.getRect(closeBtn);
      expect(closeRect.top, lessThan(viewerRect.top));
      expect(closeRect.right, greaterThan(viewerRect.right));

      await tester.tap(closeBtn);
      await tester.pumpAndSettle();
      expect(closeBtn, findsNothing);
    },
  );
}
