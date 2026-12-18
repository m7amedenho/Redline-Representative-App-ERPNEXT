// Offline re-entry: local password verifier and PIN, with fake HTTP and an
// in-memory secure store (no real network or platform channel).

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/local_credentials.dart';
import 'package:red_erp/services/secure_store.dart';

class _FakeSecureStore implements SecureStore {
  final Map<String, String> values = {};

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);
}

ResponseBody _json(Object body, int status) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void _serverUp() {
  AuthService.debugOverrideDio(
    Dio(BaseOptions())
      ..httpClientAdapter = _FakeAdapter(
        (_) async => _json({'access_token': 'AT', 'refresh_token': 'RT'}, 200),
      ),
  );
}

void _serverDown() {
  AuthService.debugOverrideDio(
    Dio(BaseOptions())
      ..httpClientAdapter = _FakeAdapter(
        (options) async => throw DioException.connectionError(
          requestOptions: options,
          reason: 'Connection refused',
        ),
      ),
  );
}

void _serverRejects() {
  AuthService.debugOverrideDio(
    Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))
      ..httpClientAdapter = _FakeAdapter(
        (_) async => _json({'message': 'Invalid login'}, 401),
      ),
  );
}

Future<void> _onlineLogin() async {
  _serverUp();
  await AuthService.login(
    domain: 'field.example.test',
    username: 'Rep',
    password: 'secret-1',
  );
}

void main() {
  late _FakeSecureStore store;

  setUp(() {
    store = _FakeSecureStore();
    AuthService.debugOverrideStore(store);
  });

  test('online login stores a salted verifier, never the password', () async {
    await _onlineLogin();
    final joined = store.values.values.join(' ');
    expect(joined, isNot(contains('secret-1')));
    expect(store.values.keys, contains('red_erp_offline_password_v1'));
  });

  test('server down: same user + correct password reopens session', () async {
    await _onlineLogin();
    _serverDown();
    final result = await AuthService.login(
      domain: 'https://field.example.test/',
      username: ' rep ',
      password: 'secret-1',
    );
    expect(result.offline, isTrue);
    expect(result.refreshToken, 'RT');
  });

  test('server down: wrong password is refused', () async {
    await _onlineLogin();
    _serverDown();
    await expectLater(
      AuthService.login(
        domain: 'field.example.test',
        username: 'rep',
        password: 'wrong',
      ),
      throwsA(isA<AuthException>()),
    );
  });

  test('server down: a different user cannot enter offline', () async {
    await _onlineLogin();
    _serverDown();
    await expectLater(
      AuthService.login(
        domain: 'field.example.test',
        username: 'someone-else',
        password: 'secret-1',
      ),
      throwsA(isA<AuthException>()),
    );
  });

  test('server rejection is never bypassed by the local verifier', () async {
    await _onlineLogin();
    _serverRejects();
    await expectLater(
      AuthService.login(
        domain: 'field.example.test',
        username: 'rep',
        password: 'secret-1',
      ),
      throwsA(
        isA<AuthException>().having((e) => e.serverRejected, 'rejected', true),
      ),
    );
  });

  test('PIN works offline and locks out after 5 wrong tries', () async {
    await _onlineLogin();
    await AuthService.setPin('2468');
    expect(await AuthService.hasPin(), isTrue);
    expect((await AuthService.verifyPin('2468')).result, PinResult.ok);

    for (var i = 1; i < LocalCredentials.maxPinAttempts; i++) {
      final check = await AuthService.verifyPin('0000');
      expect(check.result, PinResult.wrong);
      expect(check.attemptsLeft, LocalCredentials.maxPinAttempts - i);
    }
    expect((await AuthService.verifyPin('0000')).result, PinResult.lockedOut);
    expect(await AuthService.hasPin(), isFalse);
  });

  test('correct PIN resets the failure counter', () async {
    await _onlineLogin();
    await AuthService.setPin('1357');
    await AuthService.verifyPin('0000');
    await AuthService.verifyPin('0000');
    expect((await AuthService.verifyPin('1357')).result, PinResult.ok);
    expect(
      (await AuthService.verifyPin('0000')).attemptsLeft,
      LocalCredentials.maxPinAttempts - 1,
    );
  });

  test('PIN must be 4-6 digits', () {
    expect(LocalCredentials.isValidPin('123'), isFalse);
    expect(LocalCredentials.isValidPin('12a4'), isFalse);
    expect(LocalCredentials.isValidPin('1234'), isTrue);
  });

  test('logout clears password verifier and PIN', () async {
    await _onlineLogin();
    await AuthService.setPin('2468');
    await AuthService.clearSession();
    expect(await AuthService.hasPin(), isFalse);
    expect(store.values.containsKey('red_erp_offline_password_v1'), isFalse);
  });
}
