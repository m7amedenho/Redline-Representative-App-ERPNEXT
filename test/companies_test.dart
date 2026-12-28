import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/utils/companies.dart';
import 'package:red_erp/widgets/company_setting.dart';

class _Store implements SecureStore {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> delete(String key) async {}
}

const all = ['بذور', 'مبيدات', 'المشتل'];

void main() {
  final companies = Companies.instance;
  tearDown(() => companies.debugSet(const []));

  test('one company: nothing is asked for or changed', () {
    companies.debugSet(['بذور'], fallback: 'بذور');
    expect(companies.names, isEmpty);
    expect(companies.current, isNull);
    expect(Companies.key('recent'), 'recent');
    expect(Companies.filter, isNull);
  });

  test('several: the default until another is picked', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    CacheService.useTestDatabase(db);
    addTearDown(db.close);
    AuthService.debugOverrideStore(_Store());
    companies.debugSet(all, fallback: 'بذور');
    expect(companies.current, 'بذور');
    await companies.pick('غيرها');
    expect(companies.current, 'بذور');
    await companies.pick('مبيدات');
    expect(companies.current, 'مبيدات');
    expect(Companies.key('recent'), 'recent|مبيدات');
    expect(Companies.filter, [
      ['company', '=', 'مبيدات'],
    ]);
  });

  test('another session starts without the last company', () {
    companies.debugSet(all, fallback: 'بذور');
    AuthService.sessionEpoch++;
    expect(companies.current, isNull);
  });

  testWidgets('shown in the settings only when there is a choice', (
    tester,
  ) async {
    companies.debugSet(['بذور']);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CompanySetting())),
    );
    expect(find.text('الشركة'), findsNothing);
    companies.debugSet(all, fallback: 'بذور');
    await tester.pump();
    expect(find.text('بذور'), findsOneWidget);
    await tester.tap(find.text('الشركة'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNWidgets(4));
  });
}
