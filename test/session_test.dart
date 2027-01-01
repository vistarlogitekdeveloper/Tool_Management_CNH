import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cnh_tms/app.dart';
import 'package:cnh_tms/core/network/api_client.dart';
import 'package:cnh_tms/core/network/api_exception.dart';
import 'package:cnh_tms/core/providers.dart';
import 'package:cnh_tms/core/storage/token_storage.dart';
import 'package:cnh_tms/features/auth/data/auth_controller.dart';
import 'package:cnh_tms/features/auth/presentation/login_screen.dart';
import 'package:cnh_tms/features/shell/presentation/app_shell.dart';

/// A server that does not answer is not a sign-out.

/// Answers as the module's own server does: 401 for an access token it does not
/// know, and refresh tokens that work once.
///
/// While [down] is set, the paths in [downFor] get that instead: an int is that
/// HTTP status, 'drop' a dropped connection, 'page' the sign-in page of a Wi-Fi
/// network, 'block' the 403 page of a company proxy, 'wait' no answer at all.
class _Server implements HttpClientAdapter {
  _Server({this.down, this.downFor = ''});
  Object? down;
  String downFor;

  String access = 'a1';
  String refresh = 'r1';

  /// The answer to GET /auth/me for a good token, when it is not the user.
  int? meStatus;

  /// The server also answers a refresh token that it replaced a moment ago.
  bool grace = false;
  final _replaced = <String>{};
  final _issued = <String>{};

  /// Every call, as `path token`.
  final calls = <String>[];
  int count(String path) => calls.where((c) => c.startsWith('$path ')).length;

  /// The options of the last renewal.
  RequestOptions? renewal;

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add('${options.path} ${options.headers['Authorization']}');
    if (options.path == '/auth/refresh') renewal = options;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (down != null && options.path.contains(downFor)) {
      switch (down) {
        case 'drop':
          throw DioException.connectionError(
              requestOptions: options, reason: 'XMLHttpRequest onError');
        case 'wait':
          return Completer<ResponseBody>().future;
        case 'page':
          return _html(200);
        case 'block':
          return _html(403);
        default:
          return _refuse(down as int, 'ERROR');
      }
    }
    if (options.path == '/auth/refresh') {
      final sent = (options.data as Map)['refreshToken'] as String;
      if (sent != refresh && !(grace && _replaced.contains(sent))) {
        return _refuse(401, 'UNAUTHORIZED');
      }
      _replaced.add(sent);
      final next = int.parse(refresh.substring(1)) + 1;
      access = 'a$next';
      refresh = 'r$next';
      _issued.add('Bearer $access');
      return _json(200, {
        'success': true,
        'data': {'accessToken': access, 'refreshToken': refresh, 'user': _user},
      });
    }
    final token = options.headers['Authorization'];
    if (token != 'Bearer $access' && !(grace && _issued.contains(token))) {
      return _refuse(401, 'UNAUTHORIZED');
    }
    if (options.path == '/auth/me') {
      return meStatus == null
          ? _json(200, {'success': true, 'data': _user})
          : _refuse(meStatus!, 'ORG_INACTIVE');
    }
    return _json(200, {'success': true, 'data': null});
  }

  ResponseBody _refuse(int status, String code) => _json(status, {
        'success': false,
        'error': {'code': code, 'message': 'no'},
      });

  ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  ResponseBody _html(int status) =>
      ResponseBody.fromString('<html>Plant Wi-Fi</html>', status, headers: {
        Headers.contentTypeHeader: ['text/html'],
      });

  @override
  void close({bool force = false}) {}
}

const _user = {
  'id': 7,
  'username': 'sunil.k',
  'fullName': 'Sunil K',
  'role': {'id': 1, 'code': 'STORE', 'name': 'Tool Store'},
  'permissions': <String>[],
  'modules': <String>['dashboard'],
};

late Map<String, String> _secure;

/// The two tokens on the device.
List<String?> _saved() => [_secure['tms.access_token'], _secure['tms.refresh_token']];

Future<TokenStorage> _device(
    {String? access = 'a1', String? refresh = 'r1', bool profile = true}) {
  _secure = {
    if (access != null) 'tms.access_token': access,
    if (refresh != null) 'tms.refresh_token': refresh,
  };
  FlutterSecureStorage.setMockInitialValues(_secure);
  SharedPreferences.setMockInitialValues({if (profile) 'tms.user': jsonEncode(_user)});
  return TokenStorage.create();
}

void main() {
  setUpAll(() => initializeDateFormatting('en_IN'));

  group('at start', () {
    late ProviderContainer container;
    FlutterExceptionHandler? report;

    Future<void> open(WidgetTester t, _Server server, TokenStorage storage) async {
      // The square letters of the test font are too wide for the sign-in page.
      report = FlutterError.onError;
      FlutterError.onError = (details) {
        if (!'${details.exception}'.contains('overflowed')) report?.call(details);
      };
      t.view.physicalSize = const Size(1500, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      container = ProviderContainer(
          overrides: [tokenStorageProvider.overrideWithValue(storage)]);
      container.read(apiClientProvider).raw.httpClientAdapter = server;
      await t.pumpWidget(
          UncontrolledProviderScope(container: container, child: const CnhTmsApp()));
    }

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await t.pump(const Duration(minutes: 5));
      FlutterError.onError = report;
    }

    final message = find.text('Cannot reach the server');

    for (final down in ['drop', 500, 503, 429, 'page', 'block']) {
      for (final (access, downFor) in [('a1', '/auth/'), ('expired', '/auth/refresh')]) {
        testWidgets('no answer ($down, $access token): it opens as who it knows', (t) async {
          final server = _Server(down: down, downFor: downFor);
          await open(t, server, await _device(access: access));
          await settle(t);
          expect(find.byType(AppShell), findsOneWidget);
          expect(find.byType(LoginScreen), findsNothing);
          expect(_saved(), [access, 'r1']);

          server.down = null;
          final asked = server.count('/auth/me');
          await t.pump(const Duration(seconds: 10));
          await settle(t);
          expect(server.count('/auth/me'), greaterThan(asked), reason: 'it asks again by itself');
          final answered = server.count('/auth/me');
          await t.pump(const Duration(minutes: 1));
          expect(server.count('/auth/me'), answered, reason: 'and stops asking');
          await close(t);
        });

        testWidgets('no answer ($down, $access token), profile not known: it says so', (t) async {
          final server = _Server(down: down, downFor: downFor);
          await open(t, server, await _device(access: access, profile: false));
          await settle(t);
          expect(message, findsOneWidget);
          expect(find.byType(AppShell), findsNothing);
          expect(find.byType(LoginScreen), findsNothing);
          expect(_saved(), [access, 'r1']);

          server.down = null;
          await t.pump(const Duration(seconds: 10));
          await settle(t);
          expect(find.byType(AppShell), findsOneWidget);
          expect(container.read(currentUserProvider)?.fullName, 'Sunil K');
          await close(t);
        });
      }
    }

    testWidgets('renewed, but then no answer: still signed in', (t) async {
      final server = _Server();
      await open(t, server, await _device(access: 'expired'));
      // The renewal is answered, the repeated request is not.
      while (server.count('/auth/refresh') == 0) {
        await t.pump(const Duration(milliseconds: 1));
      }
      server
        ..down = 503
        ..downFor = '/auth/me';
      await settle(t);
      expect(find.byType(AppShell), findsOneWidget);
      expect(_saved(), ['a2', 'r2']);
      await close(t);
    });

    testWidgets('Try again asks at once', (t) async {
      final server = _Server(down: 'drop');
      await open(t, server, await _device(profile: false));
      await settle(t);
      server.down = null;
      await t.tap(find.text('Try again'));
      await settle(t);
      expect(find.byType(AppShell), findsOneWidget);
      await close(t);
    });

    testWidgets('someone else can sign in instead', (t) async {
      final server = _Server(down: 'drop');
      await open(t, server, await _device(profile: false));
      await settle(t);
      await t.tap(find.text('Sign in as someone else'));
      await settle(t);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(_saved(), [null, null]);

      server.down = null;
      final asked = server.calls.length;
      await t.pump(const Duration(minutes: 1));
      expect(server.calls.length, asked);
      await close(t);
    });

    testWidgets('while it asks, a loader and not the sign-in page', (t) async {
      await open(t, _Server(down: 'wait'), await _device(profile: false));
      await settle(t);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      expect(message, findsNothing);
      await close(t);
    });

    for (final profile in [true, false]) {
      testWidgets('a dead refresh token (401) signs out (profile known: $profile)', (t) async {
        await open(t, _Server()..refresh = 'r9', await _device(access: 'expired', profile: profile));
        await settle(t);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(_saved(), [null, null]);
        await close(t);
      });

      testWidgets('a refusal of the user (403) signs out (profile known: $profile)', (t) async {
        await open(t, _Server()..meStatus = 403, await _device(profile: profile));
        await settle(t);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(_saved(), [null, null]);
        await close(t);
      });
    }

    testWidgets('a sign-out while the server is away stays one', (t) async {
      final server = _Server(down: 'drop');
      await open(t, server, await _device());
      await settle(t);
      unawaited(container.read(authControllerProvider.notifier).logout());
      await settle(t);
      server.down = null;
      final asked = server.count('/auth/me');
      await t.pump(const Duration(seconds: 20));
      await settle(t);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(server.count('/auth/me'), asked);
      await close(t);
    });

    testWidgets('without a saved session: the sign-in page, also offline', (t) async {
      final server = _Server(down: 'drop');
      await open(t, server, await _device(access: null, refresh: null, profile: false));
      await settle(t);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(server.calls, isEmpty);
      await close(t);
    });
  });

  group('in use', () {
    late _Server server;
    late TokenStorage storage;
    late ApiClient api;
    late int expired;

    setUp(() async {
      storage = await _device(access: 'expired');
      server = _Server();
      expired = 0;
      api = ApiClient(storage: storage);
      api.raw.httpClientAdapter = server;
      api.onSessionExpired.listen((_) => expired++);
    });

    Future<Object?> failure(Future<Object?> call) async {
      try {
        await call;
        return null;
      } catch (e) {
        return e;
      }
    }

    test('requests at the same time share one renewal', () async {
      await Future.wait<Object?>([api.get('/tools'), api.get('/alerts'), api.get('/issues')]);
      expect(server.count('/auth/refresh'), 1);
      expect(_saved(), ['a2', 'r2']);
    });

    test('a renewal does not wait for ever', () async {
      await api.get<Object?>('/tools');
      expect(server.renewal!.connectTimeout, isNotNull);
      expect(server.renewal!.receiveTimeout, isNotNull);
    });

    for (final down in ['drop', 500, 429, 'page', 'block']) {
      test('a renewal without an answer ($down) keeps the session', () async {
        server
          ..down = down
          ..downFor = '/auth/refresh';
        final failures = await Future.wait([
          failure(api.get('/tools')),
          failure(api.post('/issues', data: {})),
          failure(api.download('/reports/x/export')),
        ]);
        for (final f in failures) {
          expect((f as ApiException).isNetwork, isTrue);
          expect(f.message, 'Cannot reach the TMS server. Check your connection, then try again.');
        }
        expect(server.count('/auth/refresh'), 1);
        expect(expired, 0);
        expect(_saved(), ['expired', 'r1']);

        server.down = null;
        await api.get<Object?>('/tools');
        expect(server.count('/auth/refresh'), 2);
        expect(_saved(), ['a2', 'r2']);
        expect(server.calls.where((c) => !c.startsWith('/auth/refresh')),
            everyElement(contains(' Bearer ')));
      });
    }

    test('a refused renewal ends the session', () async {
      server.refresh = 'r9';
      final f = await failure(api.get('/tools'));
      expect((f as ApiException).statusCode, 401);
      expect(expired, 1);
      expect(_saved(), [null, null]);
    });

    Future<void> renewing() async {
      while (server.count('/auth/refresh') == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    }

    test('a renewal answered after the sign-out does not bring it back', () async {
      final call = failure(api.get('/tools'));
      await renewing();
      await storage.clear();
      expect(await call, isNotNull);
      expect(_saved(), [null, null]);
      expect(storage.cachedUser, isNull);
    });

    test('a refusal of the old session leaves the next one alone', () async {
      server.refresh = 'r9';
      final call = failure(api.get('/tools'));
      await renewing();
      await storage.saveTokens(accessToken: 'new', refreshToken: 'new');
      expect(await call, isNotNull);
      expect(expired, 0);
      expect(_saved(), ['new', 'new']);
    });
  });

  group('two open tabs', () {
    late _Server server;
    late TokenStorage first, second;
    late ApiClient firstTab, secondTab;
    late List<String> expired;

    /// An access token as the server makes them: only who it is for matters here.
    String tokenOf(int person, String rest) =>
        'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': person}))).replaceAll('=', '')}.$rest';

    setUp(() async {
      server = _Server();
      expired = [];
      first = await _device(access: 'expired');
      // The same store, and a memory of its own.
      second = await TokenStorage.create();
      ApiClient tab(String name, TokenStorage storage) {
        final api = ApiClient(storage: storage);
        api.raw.httpClientAdapter = server;
        api.onSessionExpired.listen((_) => expired.add(name));
        return api;
      }

      firstTab = tab('first', first);
      secondTab = tab('second', second);
    });

    test('the second tab uses the pair the first one got', () async {
      await firstTab.get<Object?>('/tools');
      await secondTab.get<Object?>('/tools');
      expect(server.count('/auth/refresh'), 1);
      expect(second.refreshToken, 'r2');
      expect(_saved(), ['a2', 'r2']);
      expect(expired, isEmpty);
    });

    test('that pair has run out as well: it is renewed, with the newer token', () async {
      await firstTab.get<Object?>('/tools');
      server.access = 'a-later';
      await secondTab.get<Object?>('/tools');
      expect(server.count('/auth/refresh'), 2);
      expect(_saved(), ['a3', 'r3']);
      expect(expired, isEmpty);
    });

    test('both renew at the same moment: both stay signed in', () async {
      server.grace = true;
      await Future.wait<Object?>([firstTab.get('/tools'), secondTab.get('/tools')]);
      await Future.wait<Object?>([firstTab.get('/alerts'), secondTab.get('/alerts')]);
      expect(server.count('/auth/refresh'), 2);
      expect(expired, isEmpty);
    });

    test('a server without the 60 seconds: the refused tab uses what the other one got', () async {
      // The second tab asks with r1 while the first one has just replaced it.
      server.refresh = 'r2';
      server.access = 'a2';
      final call = secondTab.get<Object?>('/tools');
      while (server.count('/auth/refresh') == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await first.saveTokens(accessToken: 'a2', refreshToken: 'r2');
      await call;
      expect(second.refreshToken, 'r2');
      expect(expired, isEmpty);
    });

    test('signed out in the other tab: this one asks nothing and says so', () async {
      await first.clear();
      await expectLater(secondTab.get<Object?>('/tools'), throwsA(isA<ApiException>()));
      expect(server.count('/auth/refresh'), 0);
      expect(expired, ['second']);
      expect(second.hasSession, isFalse);
      expect(_saved(), [null, null]);
    });

    test('signed out in the other tab while this one renews: it stays signed out', () async {
      final call = expectLater(secondTab.get<Object?>('/tools'), throwsA(isA<ApiException>()));
      while (server.count('/auth/refresh') == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await first.clear();
      await call;
      expect(expired, ['second']);
      expect(_saved(), [null, null]);
    });

    test('someone else signed in there: this tab ends and leaves their session alone', () async {
      final mine = tokenOf(7, 'old'), theirs = tokenOf(8, 'new');
      await first.saveTokens(accessToken: mine, refreshToken: 'r1');
      await second.saveTokens(accessToken: mine, refreshToken: 'r1');
      await first.saveTokens(accessToken: theirs, refreshToken: 'theirs');
      await expectLater(secondTab.get<Object?>('/tools'), throwsA(isA<ApiException>()));
      expect(server.count('/auth/refresh'), 0);
      expect(expired, ['second']);
      expect(second.hasSession, isFalse);
      expect(_saved(), [theirs, 'theirs']);
    });
  });
}
