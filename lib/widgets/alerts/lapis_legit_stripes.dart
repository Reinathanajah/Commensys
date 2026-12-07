import 'package:flutter/material.dart';

import '../../models/incident.dart';

const double kLapisStripeWidth = 5.5;
const double kLapisRecommendedMinScore = 0.40;

const Map<String, Color> kLapisStripeColors = {
  'darurat': Color(0xFFDC2626),
  'moderate': Color(0xFFC94A0A),
  'normal': Color(0xFF16A34A),
  'lainnya': Color(0xFF64748B),
  'recommended': Color(0xFF1D4ED8),
  'accepted': Color(0xFFEC4899),
  'resolved': Color(0xFF14532D),
};

String resolvePriorityStripeKey(String urgency) => switch (urgency.trim().toUpperCase()) {
      'P1' || 'EMERGENCY' || 'CRITICAL' => 'darurat',
      'P2' || 'URGENT' || 'MODERATE' || 'HIGH' => 'moderate',
      'P3' || 'NORMAL' || 'MEDIUM' => 'normal',
      _ => 'lainnya',
    };

bool isIncidentRecommendedStripe(Incident inc) {
  if (inc.isExcludedByPreference) return false;
  if (inc.surveyMatch != null) return inc.surveyMatchScore > kLapisRecommendedMinScore;
  if (inc.cardStripes.contains('recommended')) return true;
  return inc.recommendedFlag == true && inc.surveyMatch == null;
}

List<String> resolveLapisLegitStripeKeys(Incident inc) {
  final status = inc.status.trim().toLowerCase();
  if (status == 'resolved') return const ['resolved'];
  final keys = <String>[resolvePriorityStripeKey(inc.urgency)];
  if (isIncidentRecommendedStripe(inc)) keys.add('recommended');
  if (status == 'accepted') keys.add('accepted');
  return keys;
}

Color resolveLapisStripeColor(String key) => kLapisStripeColors[key] ?? kLapisStripeColors['lainnya']!;

Widget buildLapisLegitStripeOverlay(Incident inc, {double stripeWidth = kLapisStripeWidth}) {
  final keys = resolveLapisLegitStripeKeys(inc);
  return Positioned(
    key: Key('lapis_stripes_${inc.id}'),
    left: 0,
    top: 0,
    bottom: 0,
    child: IgnorePointer(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final key in keys)
            Container(
              key: Key('lapis_stripe_${inc.id}_$key'),
              width: stripeWidth,
              color: resolveLapisStripeColor(key),
            ),
        ],
      ),
    ),
  );
}

bool isActiveAcceptedByVolunteer(Incident inc, String? userId) {
  final uid = (userId ?? '').trim();
  if (uid.isEmpty || inc.status.trim().toLowerCase() != 'accepted') return false;
  return (inc.acceptedBy ?? '').trim() == uid || inc.acceptedVolunteers.any((v) => v.trim() == uid);
}

Incident? findActiveAcceptedIncident(
  Iterable<Incident> incidents,
  String? userId, {
  String? excludeIncidentId,
}) {
  for (final inc in incidents) {
    if (excludeIncidentId != null && inc.id == excludeIncidentId) continue;
    if (isActiveAcceptedByVolunteer(inc, userId)) return inc;
  }
  return null;
}

/// Thin red accent along top, bottom, and right edges without colliding with left Lapis Legit stripes.
List<Widget> buildTakenEventOuterRedStripeOverlays(
  Incident inc, {
  required double leftStripeWidth,
  double thickness = 3.5,
}) {
  const red = Color(0xFFDC2626);
  final safeLeft = leftStripeWidth > 0 ? leftStripeWidth + 2.0 : 0.0;
  return <Widget>[
    Positioned(
      key: Key('taken_red_stripe_top_${inc.id}'),
      top: 0,
      left: safeLeft,
      right: 0,
      height: thickness,
      child: const IgnorePointer(child: ColoredBox(color: red)),
    ),
    Positioned(
      key: Key('taken_red_stripe_bottom_${inc.id}'),
      bottom: 0,
      left: safeLeft,
      right: 0,
      height: thickness,
      child: const IgnorePointer(child: ColoredBox(color: red)),
    ),
    Positioned(
      key: Key('taken_red_stripe_right_${inc.id}'),
      top: 0,
      bottom: 0,
      right: 0,
      width: thickness,
      child: const IgnorePointer(child: ColoredBox(color: red)),
    ),
  ];
}
