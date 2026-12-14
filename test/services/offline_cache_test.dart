import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/erp_service.dart';

void main() {
  late AppDatabase db;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    CacheService.useTestDatabase(db);
  });
  tearDown(() => db.close());

  test(
    'a new search uses the full local snapshot without waiting for HTTP',
    () async {
      await CacheService.getListCached(
        cacheDoctype: 'Customer_master',
        cacheKey: 'master',
        fetch: () async => List.generate(100, (i) => {'name': 'C$i'}),
      );
      final rows = await CacheService.getSearchListCached(
        cacheDoctype: 'Customer_master',
        fetch: () async => fail('network call'),
        searchFilter: (row) => row['name'] == 'C99',
      );
      expect(rows.single['name'], 'C99');
    },
  );

  test('failed refresh preserves the last successful prices', () async {
    await CacheService.getListCached(
      cacheDoctype: 'Item Price_master',
      cacheKey: 'master',
      fetch: () async => [
        {'price_list_rate': 180},
      ],
    );
    final result = await CacheService.getListCached(
      cacheDoctype: 'Item Price_master',
      cacheKey: 'master',
      fetch: () async => throw const ErpException('offline'),
    );
    expect(result.fromCache, isTrue);
    expect(result.rows.single['price_list_rate'], 180);
  });
}
