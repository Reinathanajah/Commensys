import 'package:commencys/models/assignment_offer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'AssignmentOffer.fromMap keeps distanceM/etaMinutes/routeDescription null when absent',
    () {
      final offer = AssignmentOffer.fromMap({
        'id': 'inc-no-eta',
        'title': 'Tiang Listrik Miring',
        'category': 'facility',
        'urgency': 'P2',
        'status': 'broadcast',
        'latitude': -6.36,
        'longitude': 106.83,
        'created_at': '2026-11-14T10:00:00Z',
      });

      expect(offer.incidentId, 'inc-no-eta');
      expect(offer.distanceM, isNull);
      expect(offer.etaMinutes, isNull);
      expect(
        offer.routeDescription,
        isNot('Jl. Prof. DR. Prof. Baharuddin Jusuf Habibie'),
      );
      expect(offer.isPending, isTrue);
    },
  );
}
