import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:red_erp/services/notification_route_resolver.dart';

void main() {
  test('material movement notifications open shipments in my way', () {
    expect(
      resolveNotificationRoute('Material Request', 'MR-1'),
      '/material-request',
    );
    expect(
      resolveNotificationRoute('Stock Entry', 'STE-1'),
      '/material-request?tab=1',
    );
  });

  test('business documents keep their detail route', () {
    expect(
      resolveNotificationRoute('Sales Invoice', 'SINV-1'),
      '/document/Sales%20Invoice/SINV-1',
    );
  });

  // By this the app knows that a document is already in front of the user.
  testWidgets('the open document is recognised by its route', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const SizedBox()),
        GoRoute(
          path: '/document/:doctype/:name',
          builder: (_, _) => const SizedBox(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    final route = resolveNotificationRoute('Customer Visit', 'زيارة 1/2');
    expect(router.state.uri, isNot(Uri.parse(route)));
    unawaited(router.push(route));
    await tester.pumpAndSettle();
    expect(router.state.uri, Uri.parse(route));
  });
}
