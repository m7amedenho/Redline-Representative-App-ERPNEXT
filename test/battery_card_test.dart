import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/widgets/battery_card.dart';

class _Store implements SecureStore {
  final data = <String, String>{};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

void main() {
  const channel = MethodChannel('redline/background_notices');
  late bool free;
  late int opened;
  late _Store store;

  setUp(() {
    free = false;
    opened = 0;
    BatteryRequest.onAndroid = true;
    BatteryRequest.store = store = _Store();
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'openAppSettings') opened++;
          return call.method == 'batteryUnrestricted' ? free : null;
        });
  });

  Future<void> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late BuildContext home;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              home = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    BatteryRequest.askWhenDue(home);
    await tester.pumpAndSettle();
  }

  testWidgets('asks at the first opening, then not for a week', (tester) async {
    await open(tester);
    expect(find.byType(BatteryCard), findsOneWidget);
    await tester.ensureVisible(find.text('لاحقًا'));
    await tester.tap(find.text('لاحقًا'));
    await tester.pumpAndSettle();
    await open(tester);
    expect(find.byType(BatteryCard), findsNothing);

    store.data.updateAll(
      (_, _) =>
          DateTime.now().subtract(const Duration(days: 8)).toIso8601String(),
    );
    await open(tester);
    expect(find.byType(BatteryCard), findsOneWidget);
    await tester.ensureVisible(find.text('لاحقًا'));
    await tester.tap(find.text('لاحقًا'));
    await tester.pumpAndSettle();
  });

  testWidgets('closes by itself once it was done in the settings', (
    tester,
  ) async {
    await open(tester);
    await tester.ensureVisible(find.text('فتح الإعدادات'));
    await tester.tap(find.text('فتح الإعدادات'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    Future<void> away() async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    await away();
    expect(find.byType(BatteryCard), findsOneWidget, reason: 'not done yet');
    free = true;
    await away();
    expect(find.byType(BatteryCard), findsNothing);
    expect(find.textContaining('تم التفعيل'), findsOneWidget);
  });

  testWidgets('asks nothing of a phone that already allows it', (tester) async {
    free = true;
    await open(tester);
    expect(find.byType(BatteryCard), findsNothing);
  });
}
