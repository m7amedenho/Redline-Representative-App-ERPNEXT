import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/screens/treasury_screen.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/site_settings.dart';

class _Store implements SecureStore {
  final data = <String, String>{
    'red_erp_domain': 'https://erp.example.com',
    'red_erp_access_token': 'AT',
    'red_erp_refresh_token': 'RT',
    'red_erp_session_user': 'https://erp.example.com|boss@x.com',
  };
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// Refuses a long address, as gunicorn does.
class _Server implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    await body?.drain<void>();
    final tooLong = o.uri.toString().length > 4094;
    final names = o.data is Map ? (o.data as Map)['names'] as String : '[]';
    return ResponseBody.fromString(
      jsonEncode({
        'message': {for (final n in jsonDecode(names) as List) n: 7},
      }),
      tooLong ? 400 : 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  test('whoever sees every treasury gets their balances too', () async {
    final folder = Directory.systemTemp.createTempSync('balances');
    addTearDown(() => folder.deleteSync(recursive: true));
    SiteSettings.debugRoot = Directory('${folder.path}/site');
    SiteSettings.instance.debugReset();
    AuthService.debugOverrideStore(_Store());
    ErpService.debugOverrideDio(Dio()..httpClientAdapter = _Server());
    final names = [
      for (var i = 0; i < 30; i++) 'الخزينة الرئيسية - المبيدات - رقم $i',
    ];
    expect(await fetchTreasuryBalances(names), {for (final n in names) n: 7});
  });
}
