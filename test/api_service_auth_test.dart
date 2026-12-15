import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/api_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.onSessionExpired = null;
  });

  test(
    'login saves accessToken and refreshToken, then refreshes and retries',
    () async {
      final financeTokens = <String?>[];
      var refreshCalls = 0;
      ApiService.httpClient = MockClient((request) async {
        if (request.url.path.endsWith('/bnk/auth/login')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'bnk-access',
              'refreshToken': 'refresh-one',
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/bnk/auth/refresh')) {
          refreshCalls++;
          expect(request.headers['x-access-token'], isNull);
          expect(jsonDecode(request.body), {'refreshToken': 'refresh-one'});
          return http.Response(
            jsonEncode({
              'accessToken': 'bnk-access-rotated',
              'refreshToken': 'refresh-two',
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/finance/init')) {
          financeTokens.add(request.headers['x-access-token']);
          if (financeTokens.length == 1) return http.Response('', 401);
          return http.Response('{"ok":true}', 200);
        }
        return http.Response('Unexpected request', 500);
      });

      expect(await ApiService.login('user@example.com', 'password'), isTrue);
      expect(await ApiService.getToken(), 'bnk-access');
      expect(await ApiService.getRefreshToken(), 'refresh-one');
      expect(await ApiService.getInitialData(), {'ok': true});
      expect(financeTokens, ['bnk-access', 'bnk-access-rotated']);
      expect(refreshCalls, 1);
      expect(await ApiService.getRefreshToken(), 'refresh-two');
    },
  );

  test('Groq uses the BNK access token in x-access-token', () async {
    String? groqToken;
    ApiService.httpClient = MockClient((request) async {
      if (request.url.path.endsWith('/bnk/auth/register')) {
        return http.Response(
          jsonEncode({'token': 'bnk-access', 'refreshToken': 'refresh-one'}),
          201,
        );
      }
      if (request.url.path.endsWith('/groq/chat/completions')) {
        groqToken = request.headers['x-access-token'];
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'ok'},
              },
            ],
          }),
          200,
        );
      }
      return http.Response('Unexpected request', 500);
    });

    expect(
      await ApiService.register(
        fullName: 'User',
        email: 'user@example.com',
        password: 'password',
      ),
      isTrue,
    );
    await ApiService.groqChatCompletion([
      {'role': 'user', 'content': 'hello'},
    ]);

    expect(groqToken, 'bnk-access');
  });

  test('versioned household requests attach the access token', () async {
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({'sub': '42'})))
        .replaceAll('=', '');
    final accessToken = 'header.$payload.signature';
    await ApiService.saveTokens(
      accessToken: accessToken,
      refreshToken: 'refresh-token',
    );
    ApiService.httpClient = MockClient((request) async {
      expect(request.url.path, endsWith('/api/v1/households'));
      expect(request.headers['x-access-token'], accessToken);
      return http.Response('{"households":[]}', 200);
    });

    expect(await ApiService.getAuthenticatedUserId(), '42');
    expect(
      await ApiService.requestJson(method: 'GET', path: '/v1/households'),
      {'households': []},
    );
  });

  test(
    'an access token without a refresh token does not start a session',
    () async {
      ApiService.httpClient = MockClient((request) async {
        return http.Response(jsonEncode({'token': 'access-only'}), 200);
      });

      expect(await ApiService.login('user@example.com', 'password'), isFalse);
      expect(await ApiService.getToken(), isNull);
      expect(await ApiService.getRefreshToken(), isNull);
    },
  );

  test(
    'failed refresh clears both tokens and signals session expiry',
    () async {
      var expired = false;
      var refreshCalls = 0;
      ApiService.onSessionExpired = () => expired = true;
      await ApiService.saveTokens(
        accessToken: 'bnk-access',
        refreshToken: 'refresh-one',
      );
      ApiService.httpClient = MockClient((request) async {
        if (request.url.path.endsWith('/finance/init')) {
          return http.Response('', 401);
        }
        if (request.url.path.endsWith('/bnk/auth/refresh')) {
          refreshCalls++;
          return http.Response('', 401);
        }
        return http.Response('Unexpected request', 500);
      });

      expect(await ApiService.getInitialData(), isNull);
      expect(refreshCalls, 1);
      expect(expired, isTrue);
      expect(await ApiService.getToken(), isNull);
      expect(await ApiService.getRefreshToken(), isNull);
    },
  );

  test('logout sends refreshToken and removes both local tokens', () async {
    await ApiService.saveTokens(
      accessToken: 'bnk-access',
      refreshToken: 'refresh-one',
    );
    ApiService.httpClient = MockClient((request) async {
      expect(request.url.path.endsWith('/bnk/auth/logout'), isTrue);
      expect(request.headers['x-access-token'], isNull);
      expect(jsonDecode(request.body), {'refreshToken': 'refresh-one'});
      return http.Response('', 204);
    });

    await ApiService.logout();

    expect(await ApiService.getToken(), isNull);
    expect(await ApiService.getRefreshToken(), isNull);
  });
}
