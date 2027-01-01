import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/screens/splash_screen.dart';
import 'package:red_erp/services/site_settings.dart';
import 'package:red_erp/theme/app_theme.dart';
import 'package:red_erp/widgets/app_logo.dart';

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  tearDown(SiteSettings.instance.debugReset);

  Finder imageOf<T extends ImageProvider>() =>
      find.byWidgetPredicate((w) => w is Image && w.image is T);

  testWidgets('REDLINE until the company is known, then its logo unframed', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: AppLogo(size: 96))),
    );
    expect(AppColors.accent, AppColors.redline);
    expect(imageOf<AssetImage>(), findsOneWidget);

    SiteSettings.instance.debugIdentity({
      'primary_color': '#066a28',
      'logo': {'mime': 'image/png', 'data': _png},
    });
    await tester.pump();
    expect(AppColors.accent, const Color(0xFF066A28));
    expect(imageOf<MemoryImage>(), findsOneWidget);
    expect(imageOf<AssetImage>(), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AppLogo),
        matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox || w is Padding,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'splash is the logo alone: REDLINE on black, the company on white',
    (tester) async {
      Future<Color?> show() async {
        await tester.pumpWidget(
          MaterialApp(home: SplashScreen(key: UniqueKey())),
        );
        final color = tester.widget<Scaffold>(find.byType(Scaffold));
        return color.backgroundColor;
      }

      expect(await show(), AppColors.black);
      expect(find.byType(AppLogo), findsOneWidget);
      expect(find.byType(Text), findsNothing);

      SiteSettings.instance.debugIdentity({
        'company_name': 'شركة',
        'logo': {'mime': 'image/png', 'data': _png},
      });
      expect(await show(), AppColors.white);
      expect(imageOf<MemoryImage>(), findsOneWidget);
      expect(find.byType(Text), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
