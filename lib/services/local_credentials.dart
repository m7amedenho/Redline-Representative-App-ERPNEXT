import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'secure_store.dart';

/// Device-local verifiers that let a rep re-enter the app while the ERPNext
/// server is unreachable (power or internet outage on the server side).
///
/// Only salted PBKDF2-HMAC-SHA256 hashes are stored (in secure storage);
/// never the password or PIN itself. Local unlock only re-opens the session
/// this device already holds — it never creates server access, and the
/// server still validates the stored tokens on the next request.
class LocalCredentials {
  LocalCredentials(this._store);

  final SecureStore _store;

  static const _passwordKey = 'red_erp_offline_password_v1';
  static const _pinKey = 'red_erp_pin_v1';
  static const _pinFailuresKey = 'red_erp_pin_failures';
  static const maxPinAttempts = 5;
  static const _passwordIterations = 20000;
  static const _pinIterations = 30000;

  // ---------------- password ----------------

  Future<void> rememberPassword(String scope, String password) async {
    await _store.write(
      _passwordKey,
      _encode(scope, password, _passwordIterations),
    );
  }

  /// True only when [password] matches the verifier saved for [scope] at the
  /// last successful online login on this device.
  Future<bool> verifyPassword(String scope, String password) async {
    final saved = await _store.read(_passwordKey);
    if (saved == null) return false;
    return _matches(saved, scope, password);
  }

  // ---------------- PIN ----------------

  static bool isValidPin(String pin) => RegExp(r'^\d{4,6}$').hasMatch(pin);

  Future<bool> hasPin() async => (await _store.read(_pinKey)) != null;

  Future<void> setPin(String scope, String pin) async {
    if (!isValidPin(pin)) {
      throw ArgumentError('PIN must be 4-6 digits');
    }
    await _store.write(_pinKey, _encode(scope, pin, _pinIterations));
    await _store.delete(_pinFailuresKey);
  }

  Future<void> removePin() async {
    await _store.delete(_pinKey);
    await _store.delete(_pinFailuresKey);
  }

  /// Verifies [pin]. After [maxPinAttempts] consecutive failures the PIN is
  /// wiped and the rep must sign in with the password again.
  Future<PinCheck> verifyPin(String scope, String pin) async {
    final saved = await _store.read(_pinKey);
    if (saved == null) return const PinCheck(PinResult.notSet, 0);
    if (_matches(saved, scope, pin)) {
      await _store.delete(_pinFailuresKey);
      return const PinCheck(PinResult.ok, maxPinAttempts);
    }
    final failures =
        (int.tryParse(await _store.read(_pinFailuresKey) ?? '') ?? 0) + 1;
    if (failures >= maxPinAttempts) {
      await removePin();
      return const PinCheck(PinResult.lockedOut, 0);
    }
    await _store.write(_pinFailuresKey, '$failures');
    return PinCheck(PinResult.wrong, maxPinAttempts - failures);
  }

  Future<void> clearAll() async {
    await _store.delete(_passwordKey);
    await removePin();
  }

  // ---------------- hashing ----------------

  static String _encode(String scope, String secret, int iterations) {
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List.generate(16, (_) => random.nextInt(256)),
    );
    final hash = _pbkdf2(utf8.encode('$scope\u0000$secret'), salt, iterations);
    return 'v1:$iterations:${base64Encode(salt)}:${base64Encode(hash)}';
  }

  static bool _matches(String saved, String scope, String secret) {
    final parts = saved.split(':');
    if (parts.length != 4 || parts[0] != 'v1') return false;
    final iterations = int.tryParse(parts[1]);
    if (iterations == null || iterations < 1000) return false;
    try {
      final salt = base64Decode(parts[2]);
      final expected = base64Decode(parts[3]);
      final actual = _pbkdf2(
        utf8.encode('$scope\u0000$secret'),
        salt,
        iterations,
      );
      if (actual.length != expected.length) return false;
      var diff = 0;
      for (var i = 0; i < actual.length; i++) {
        diff |= actual[i] ^ expected[i];
      }
      return diff == 0;
    } catch (_) {
      return false;
    }
  }

  /// PBKDF2-HMAC-SHA256, single 32-byte block.
  static List<int> _pbkdf2(List<int> password, List<int> salt, int rounds) {
    final hmac = Hmac(sha256, password);
    var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
    final result = List<int>.from(u);
    for (var i = 1; i < rounds; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < result.length; j++) {
        result[j] ^= u[j];
      }
    }
    return result;
  }
}

enum PinResult { ok, wrong, lockedOut, notSet }

class PinCheck {
  const PinCheck(this.result, this.attemptsLeft);
  final PinResult result;
  final int attemptsLeft;
}
