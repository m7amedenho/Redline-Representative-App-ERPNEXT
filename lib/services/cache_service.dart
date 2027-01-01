import 'package:flutter/foundation.dart' show visibleForTesting;
import 'dart:convert';

import 'package:drift/drift.dart';

import '../local_db/app_database.dart';
import '../utils/arabic_search.dart';
import 'erp_service.dart';
import 'auth_service.dart';

class CachedListResult {
  const CachedListResult({
    required this.rows,
    required this.fromCache,
    required this.cachedAt,
  });

  final List<Map<String, dynamic>> rows;

  /// True when this came from a PREVIOUS successful fetch, not the live
  /// call just made — the UI should show a "آخر تحديث: ..." hint so the
  /// rep knows it might be stale rather than silently treating it as
  /// ground truth (matters most for anything with a credit-limit/balance
  /// implication).
  final bool fromCache;

  final DateTime cachedAt;
}

/// Generic read-through cache for `getList`-shaped queries — reference
/// data a rep should still be able to *view* offline (a customer's
/// statement, outstanding invoices, prices) even though creating new
/// documents against stale numbers stays gated by the online-only rules
/// elsewhere. Keyed by an arbitrary `(cacheDoctype, cacheKey)` pair rather
/// than one real drift table per screen — the set of cacheable views will
/// grow, and this way adding one never needs a schema migration.
///
/// Deliberately only caches successful LIST fetches, not writes — this has
/// nothing to do with `SyncEngine`'s queue.
class CacheService {
  static AppDatabase _db = AppDatabase.instance;

  @visibleForTesting
  static void useTestDatabase(AppDatabase db) => _db = db;

  /// Tries the live [fetch] first. On success, caches the result and
  /// returns it fresh. On a connectivity failure, falls back to the last
  /// successful cache for this exact key, if any — and rethrows only when
  /// there's truly nothing to fall back to, or when the server genuinely
  /// rejected the request (a real rejection means it's a rule problem —
  /// showing stale data over hiding it as an error would just be
  /// confusing).
  static Future<CachedListResult> getListCached({
    required String cacheDoctype,
    required String cacheKey,
    required Future<List<Map<String, dynamic>>> Function() fetch,
  }) async {
    final epoch = AuthService.sessionEpoch;
    try {
      final rows = await fetch();
      if (epoch != AuthService.sessionEpoch) {
        throw StateError('Session changed');
      }
      final now = DateTime.now();
      await _write(cacheDoctype, cacheKey, rows, now);
      return CachedListResult(rows: rows, fromCache: false, cachedAt: now);
    } catch (e) {
      final isConnectivityFailure = e is ErpException
          ? e.isConnectivityFailure
          : false;
      if (!isConnectivityFailure) rethrow;

      final cached = await read(cacheDoctype, cacheKey);
      if (cached != null) return cached;
      rethrow;
    }
  }

  static Future<void> _write(
    String cacheDoctype,
    String cacheKey,
    List<Map<String, dynamic>> rows,
    DateTime cachedAt,
  ) {
    return _db
        .into(_db.referenceCache)
        .insertOnConflictUpdate(
          ReferenceCacheCompanion.insert(
            doctype: cacheDoctype,
            name: cacheKey,
            dataJson: jsonEncode(rows),
            cachedAt: cachedAt,
          ),
        );
  }

  /// Same contract as [getListCached], plus [onCacheHit] — called
  /// synchronously with the last cached copy (if any) BEFORE the live
  /// [fetch] even starts, so a screen can paint instantly instead of
  /// showing a spinner for however long a weak connection takes to time
  /// out. The eventual return value is still the live result (or the same
  /// cache again, on a connectivity failure) — a caller should `setState`
  /// once from [onCacheHit] and once more from the awaited return, so a
  /// slow network silently upgrades the screen from "cached" to "live"
  /// instead of blocking on it.
  static Future<CachedListResult> getListStaleWhileRevalidate({
    required String cacheDoctype,
    required String cacheKey,
    required Future<List<Map<String, dynamic>>> Function() fetch,
    required void Function(CachedListResult cached) onCacheHit,
  }) async {
    final cached = await read(cacheDoctype, cacheKey);
    if (cached != null) onCacheHit(cached);
    final epoch = AuthService.sessionEpoch;
    try {
      final rows = await fetch();
      if (epoch != AuthService.sessionEpoch) {
        throw StateError('Session changed');
      }
      final now = DateTime.now();
      await _write(cacheDoctype, cacheKey, rows, now);
      return CachedListResult(rows: rows, fromCache: false, cachedAt: now);
    } catch (e) {
      final isConnectivityFailure = e is ErpException
          ? e.isConnectivityFailure
          : false;
      if (!isConnectivityFailure) rethrow;
      if (cached != null) return cached;
      rethrow;
    }
  }

  /// Deletes every cached entry under [cacheDoctype] (every `cacheKey`
  /// variant — e.g. every workflow-state list for a doctype in Pending
  /// Approvals), so the next read is forced to go live instead of quietly
  /// keeping a copy that a just-arrived push notification says is stale.
  /// Used by [PrefetchService.handlePushRefresh] — a push telling the app
  /// "this doctype changed" invalidates rather than tries to guess which
  /// exact cache key is now wrong.
  /// Stores rows directly (for single-record lookups cached by hand).
  static Future<void> put(
    String cacheDoctype,
    String cacheKey,
    List<Map<String, dynamic>> rows,
  ) => _write(cacheDoctype, cacheKey, rows, DateTime.now());

  /// Whether a document with the request [key] is in the upload queue, or was.
  static Future<bool> isQueued(String key) async =>
      (await (_db.select(_db.syncJobs)
                ..where((t) => t.payload.contains(key))
                ..limit(1))
              .get())
          .isNotEmpty;

  static Future<void> remove(String cacheDoctype, String cacheKey) =>
      (_db.delete(_db.referenceCache)..where(
            (t) => t.doctype.equals(cacheDoctype) & t.name.equals(cacheKey),
          ))
          .go();

  static Future<void> invalidate(String cacheDoctype) {
    return (_db.delete(
      _db.referenceCache,
    )..where((t) => t.doctype.equals(cacheDoctype))).go();
  }

  static Future<CachedListResult?> read(
    String cacheDoctype,
    String cacheKey,
  ) async {
    final row =
        await (_db.select(_db.referenceCache)..where(
              (t) => t.doctype.equals(cacheDoctype) & t.name.equals(cacheKey),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    final decoded = jsonDecode(row.dataJson) as List;
    return CachedListResult(
      rows: decoded.cast<Map<String, dynamic>>(),
      fromCache: true,
      cachedAt: row.cachedAt,
    );
  }

  /// The rows of every entry of [cacheDoctype], whoever they belong to.
  static Future<List<Map<String, dynamic>>> readAll(String cacheDoctype) async {
    final entries = await (_db.select(
      _db.referenceCache,
    )..where((t) => t.doctype.equals(cacheDoctype))).get();
    return [
      for (final entry in entries)
        ...(jsonDecode(entry.dataJson) as List).cast<Map<String, dynamic>>(),
    ];
  }

  static Future<String?> savedPriceList(String customer) async {
    final customers = await read('Customer_pricing', 'master');
    if (customers != null) {
      for (final row in customers.rows) {
        if (row['name'] != customer) continue;
        final value = row['default_price_list'] as String?;
        if (value != null && value.isNotEmpty) return value;
        break;
      }
    }
    final defaults = await read('Selling_defaults', 'master');
    return defaults?.rows.firstOrNull?['price_list'] as String?;
  }

  /// Search the last complete snapshot while prefetch updates it. [query] is
  /// looked for in the row's name and title, whatever the Arabic spelling;
  /// [searchFilter] holds any other condition. The server is asked only when
  /// the snapshot has no match.
  static const _titles = [
    'customer_name',
    'item_name',
    'warehouse_name',
    'template_name',
    'title',
    'name',
  ];

  static Future<List<Map<String, dynamic>>> getSearchListCached({
    required String cacheDoctype,
    required Future<List<Map<String, dynamic>>> Function() fetch,
    String query = '',
    bool Function(Map<String, dynamic> row)? searchFilter,
  }) async {
    List<Map<String, dynamic>> search(Iterable<Map<String, dynamic>> rows) =>
        arabicSearch(
          rows,
          query,
          (row) => _titles.map((field) => row[field] ?? '').join(' '),
        );
    final cached = await read(cacheDoctype, 'master');
    if (cached != null) {
      final matches = search(
        searchFilter == null ? cached.rows : cached.rows.where(searchFilter),
      );
      if (matches.isNotEmpty) return matches;
    }
    try {
      // The server's own filter is looser, see [arabicLike].
      return search(await fetch());
    } on ErpException catch (error) {
      if (!error.isConnectivityFailure || cached == null) rethrow;
      return [];
    }
  }
}
