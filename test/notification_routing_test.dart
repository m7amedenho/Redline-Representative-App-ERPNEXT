import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/notification_route_resolver.dart';

void main() {
  test('material movement notifications open shipments in my way', () {
    expect(
      resolveNotificationRoute('Material Request', 'MR-1'),
      '/material-request',
    );
    expect(
      resolveNotificationRoute('Stock Entry', 'STE-1'),
      '/material-request',
    );
  });

  test('business documents keep their detail route', () {
    expect(
      resolveNotificationRoute('Sales Invoice', 'SINV-1'),
      '/document/Sales%20Invoice/SINV-1',
    );
  });
}
