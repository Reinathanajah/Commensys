import 'dart:convert';

import 'package:commencys/models/directory_member.dart';
import 'package:commencys/services/api/api_http_exception.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/profile_validation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('INT09 Profile Validation Helpers', () {
    test(
      'validateWhatsAppInput handles local 08, +62, formatting & rejects invalid',
      () {
        expect(validateWhatsAppInput('').valid, isTrue);
        expect(validateWhatsAppInput('').normalized, '');

        final local = validateWhatsAppInput('0812-3456-7890');
        expect(local.valid, isTrue);
        expect(local.normalized, '081234567890');

        final intl = validateWhatsAppInput('+62 (811) 799 8790');
        expect(intl.valid, isTrue);
        expect(intl.normalized, '+628117998790');

        expect(validateWhatsAppInput('abc12345').valid, isFalse);
        expect(validateWhatsAppInput('0812').valid, isFalse);
      },
    );

    test(
      'validateInstagramInput extracts URL handles and blocks content paths & illegal chars',
      () {
        expect(validateInstagramInput('').valid, isTrue);

        final atHandle = validateInstagramInput('@Wahib.Siaga_26');
        expect(atHandle.valid, isTrue);
        expect(atHandle.normalized, 'Wahib.Siaga_26');

        final urlHandle = validateInstagramInput(
          'https://www.instagram.com/ahmad_relawan/',
        );
        expect(urlHandle.valid, isTrue);
        expect(urlHandle.normalized, 'ahmad_relawan');

        expect(
          validateInstagramInput('https://instagram.com/reel/abc').valid,
          isFalse,
        );
        expect(
          validateInstagramInput('https://instagram.com/p/xyz').valid,
          isFalse,
        );
        expect(
          validateInstagramInput('https://facebook.com/user').valid,
          isFalse,
        );
        expect(validateInstagramInput('.dotlead').valid, isFalse);
        expect(validateInstagramInput('two..dots').valid, isFalse);
      },
    );
  });

  group(
    'INT09 AuthSessionService + ApiClient Profile, Password, Delete & Directory Slices',
    () {
      test(
        'signIn -> updateProfile syncs sessionNotifier & sends PATCH /api/auth/me',
        () async {
          String? seenMethod;
          String? seenPath;
          String? seenAuth;
          Map<String, dynamic>? seenBody;

          final api = ApiClient(
            baseUrl: 'http://127.0.0.1:8000',
            client: MockClient((req) async {
              seenMethod = req.method;
              seenPath = req.url.path;
              seenAuth =
                  req.headers['authorization'] ?? req.headers['Authorization'];
              if (req.url.path == '/api/auth/login') {
                return http.Response(
                  jsonEncode({
                    'access_token': 'jwt-rep-09',
                    'user': {
                      'id': 'usr_wahibjosh',
                      'username': 'wahibjosh',
                      'display_name': 'Wahib Josh',
                      'role': 'reporter',
                      'phone': '+628117998790',
                      'bio': '',
                      'instagram': '',
                      'verified': true,
                    },
                  }),
                  200,
                );
              }
              if (req.url.path == '/api/auth/me' && req.method == 'PATCH') {
                seenBody = jsonDecode(req.body) as Map<String, dynamic>;
                return http.Response(
                  jsonEncode({
                    'user': {
                      'id': 'usr_wahibjosh',
                      'username': 'wahibjosh',
                      'display_name': seenBody!['display_name'],
                      'role': 'reporter',
                      'phone': seenBody!['phone'],
                      'bio': seenBody!['bio'],
                      'instagram': seenBody!['instagram'],
                      'avatar_data': seenBody!['avatar_data'],
                      'verified': true,
                    },
                  }),
                  200,
                );
              }
              return http.Response('{"detail":"Not found"}', 404);
            }),
          );
          addTearDown(api.dispose);

          final auth = AuthSessionService(api: api, inMemoryOnly: true);
          addTearDown(auth.dispose);

          await auth.signIn(
            username: 'wahibjosh@gmail.com',
            password: 'joshwahib',
          );
          expect(auth.isAuthenticated, isTrue);

          final updated = await auth.updateProfile(
            displayName: 'Wahib Koordinator',
            bio: 'Siaga FT-UI',
            phone: '+6281234567890',
            instagram: 'wahib.ui',
            avatarData: 'data:image/png;base64,AAAA',
          );
          expect(seenMethod, 'PATCH');
          expect(seenPath, '/api/auth/me');
          expect(seenAuth, 'Bearer jwt-rep-09');
          expect(seenBody?['instagram'], 'wahib.ui');
          expect(updated?.displayName, 'Wahib Koordinator');
          expect(auth.currentSession?.bio, 'Siaga FT-UI');
          expect(auth.currentSession?.instagram, 'wahib.ui');
        },
      );

      test(
        'changePassword, deleteOwnAccount & fetchDirectory hit real backend endpoints and clean state',
        () async {
          final calls = <String>[];
          final api = ApiClient(
            baseUrl: 'http://127.0.0.1:8000',
            client: MockClient((req) async {
              calls.add('${req.method} ${req.url.path}');
              if (req.url.path == '/api/auth/login') {
                return http.Response(
                  jsonEncode({
                    'access_token': 'jwt-disp-09',
                    'user': {
                      'id': 'usr_temp09',
                      'username': 'temp09',
                      'display_name': 'Temp 09',
                      'role': 'reporter',
                      'verified': true,
                    },
                  }),
                  200,
                );
              }
              if (req.url.path == '/api/auth/change-password' &&
                  req.method == 'POST') {
                final body = jsonDecode(req.body) as Map<String, dynamic>;
                if (body['current_password'] != 'oldpass09') {
                  return http.Response(
                    jsonEncode({'detail': 'Kata sandi saat ini salah.'}),
                    401,
                  );
                }
                return http.Response(
                  jsonEncode({'status': 'password_updated'}),
                  200,
                );
              }
              if (req.url.path == '/api/users/directory' &&
                  req.method == 'GET') {
                return http.Response(
                  jsonEncode([
                    {
                      'id': 'usr_vol_ahmad',
                      'username': 'ahmad-relawan',
                      'display_name': 'Ahmad Relawan',
                      'role': 'volunteer',
                      'bio': 'Unit Reaksi Cepat',
                      'instagram': 'ahmad.ui',
                      'is_online': true,
                      'is_self': false,
                      'latitude': -6.3642,
                      'longitude': 106.8272,
                      'distance_m': 142.5,
                    },
                  ]),
                  200,
                );
              }
              if (req.url.path == '/api/auth/me' && req.method == 'DELETE') {
                return http.Response(
                  jsonEncode({
                    'status': 'account_deleted',
                    'user_id': 'usr_temp09',
                  }),
                  200,
                );
              }
              return http.Response('{"detail":"Unexpected"}', 500);
            }),
          );
          addTearDown(api.dispose);

          final auth = AuthSessionService(api: api, inMemoryOnly: true);
          addTearDown(auth.dispose);
          await auth.signIn(username: 'temp09', password: 'oldpass09');

          // Wrong current password surfaces ApiException 401
          await expectLater(
            () => api.changePassword(
              authorizationHeader: auth.currentSession!.authorizationHeader,
              currentPassword: 'wrong',
              newPassword: 'newpassword09',
            ),
            throwsA(isA<ApiHttpException>()),
          );

          final cpRes = await api.changePassword(
            authorizationHeader: auth.currentSession!.authorizationHeader,
            currentPassword: 'oldpass09',
            newPassword: 'newpassword09',
          );
          expect(cpRes['status'], 'password_updated');

          // Directory fetch parses DirectoryMember coordinates & distance
          final dirRows = await api.fetchUsersDirectory(
            authorizationHeader: auth.currentSession!.authorizationHeader,
          );
          final members = dirRows.map(DirectoryMember.fromMap).toList();
          expect(members, hasLength(1));
          expect(members.first.hasCoordinates, isTrue);
          expect(members.first.distanceM, 142.5);

          // Delete own account clears AuthSessionService
          await auth.deleteOwnAccount(password: 'newpassword09');
          expect(auth.isAuthenticated, isFalse);
          expect(auth.currentSession, isNull);
          expect(
            calls,
            containsAll([
              'POST /api/auth/change-password',
              'GET /api/users/directory',
              'DELETE /api/auth/me',
            ]),
          );
        },
      );
    },
  );
}
