import 'dart:convert';

import 'package:commencys/services/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('Wave C privacy endpoints and optional register consent serialize correctly', () async {
    final calls = <Map<String, dynamic>>[];
    final mockClient = MockClient((request) async {
      calls.add({
        'method': request.method,
        'path': request.url.path,
        'auth': request.headers['Authorization'],
        'body': request.body.isEmpty ? null : jsonDecode(request.body),
      });
      if (request.url.path == '/api/legal/current') {
        return http.Response(
          jsonEncode({
            'privacy_policy_version': '2026-04-v1',
            'terms_version': '2026-04-v1',
            'deletion_cooldown_days': 7,
          }),
          200,
        );
      }
      if (request.url.path == '/api/auth/me/export') {
        return http.Response(
          jsonEncode({'schema_version': 'commensys-pdp-export-v1', 'profile': {'id': 'u1'}}),
          200,
        );
      }
      if (request.url.path == '/api/incidents/inc-1/triage-appeal') {
        return http.Response(
          jsonEncode({'status': 'appeal_requested', 'incident_id': 'inc-1', 'needs_review': true}),
          200,
        );
      }
      if (request.url.path == '/api/auth/register') {
        return http.Response(jsonEncode({'status': 'otp_sent'}), 201);
      }
      return http.Response('{}', 404);
    });

    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: mockClient);

    final legal = await api.fetchLegalCurrent();
    expect(legal['privacy_policy_version'], '2026-04-v1');

    final exported = await api.exportMyData(authorizationHeader: 'Bearer tok-1');
    expect(exported['schema_version'], 'commensys-pdp-export-v1');

    final appeal = await api.requestTriageAppeal(
      incidentId: 'inc-1',
      reason: 'Perlu review manual karena risiko tinggi.',
      authorizationHeader: 'Bearer tok-1',
    );
    expect(appeal['status'], 'appeal_requested');

    await api.register(
      username: 'warga_uji',
      phone: '+6281234567890',
      email: 'warga@example.com',
      password: 'StrongP@ss123!',
      acceptedPrivacyTerms: true,
      privacyPolicyVersion: '2026-04-v1',
      termsVersion: '2026-04-v1',
    );

    expect(calls[0]['method'], 'GET');
    expect(calls[0]['path'], '/api/legal/current');
    expect(calls[0]['auth'], isNull);

    expect(calls[1]['method'], 'GET');
    expect(calls[1]['path'], '/api/auth/me/export');
    expect(calls[1]['auth'], 'Bearer tok-1');

    expect(calls[2]['method'], 'POST');
    expect(calls[2]['path'], '/api/incidents/inc-1/triage-appeal');
    expect((calls[2]['body'] as Map)['reason'], 'Perlu review manual karena risiko tinggi.');

    expect(calls[3]['method'], 'POST');
    expect(calls[3]['path'], '/api/auth/register');
    final regBody = calls[3]['body'] as Map<String, dynamic>;
    expect(regBody['accepted_privacy_terms'], isTrue);
    expect(regBody['privacy_policy_version'], '2026-04-v1');
    expect(regBody['terms_version'], '2026-04-v1');
  });
}

