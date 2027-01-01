import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/utils/notification_taps.dart';
import 'package:red_erp/utils/phone.dart';

class _Store implements SecureStore {
  final values = <String, String>{};
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  test('a tap reported twice opens once, also after a restart', () async {
    final store = _Store();
    final taps = NotificationTaps(store);
    expect(await Future.wait([taps.isNew('n1'), taps.isNew('n1')]), [
      true,
      false,
    ]);
    expect(await taps.isNew('n2'), isTrue);
    expect(await taps.isNew(null), isTrue);
    expect(await NotificationTaps(store).isNew('n1'), isFalse);
    for (var i = 0; i < 60; i++) {
      await taps.isNew('x$i');
    }
    expect(store.values.values.single.length, lessThan(300));
  });

  test('numbers are dialled once each and go to WhatsApp', () {
    final phones = dialable(['+20-1000000001', '01000000001', null, '', '-']);
    expect(phones, ['+201000000001']);
    expect(callUri(phones.single).toString(), 'tel:+201000000001');
    final chat = whatsappUri(phones.single, 'مبلغ 5 & 6');
    expect(chat.path, '/201000000001');
    expect(chat.queryParameters['text'], 'مبلغ 5 & 6');
  });
}
