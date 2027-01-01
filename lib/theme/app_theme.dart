import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:google_fonts/google_fonts.dart';

/// The app's palette. [accent] belongs to the site, not to the app: it is the
/// company colour from the stored identity (`SiteSettings`), REDLINE's red
/// until one is known.
class AppColors {
  AppColors._();

  static const Color black = Color(0xFF0D0D0D);
  static const Color white = Color(0xFFFFFFFF);
  static const Color lightGray = Color(0xFFF5F5F5);
  static const Color midGray = Color(0xFF666666);
  static const Color redline = Color(0xFFD62828);
  static Color accent = redline;

  /// Errors, refusals and money going out. Never the company colour.
  static const Color danger = Color(0xFFC62828);
  static const Color success = Color(0xFF1E7A3C);

  /// Needs attention soon.
  static const Color warning = Color(0xFFA85800);

  /// From 1, the same brightness, to 21, black on white.
  static double contrast(Color a, Color b) {
    final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
    return x > y ? x / y : y / x;
  }

  /// What is written over [background]: light over dark, dark over light.
  static Color on(Color background) =>
      contrast(white, background) >= 3 ? white : black;

  /// The company colour as it can be seen on a white page: itself, or darker
  /// when it is a pale one.
  static Color get accentInk {
    var ink = accent;
    for (var i = 0; i < 12 && contrast(ink, white) < 3; i++) {
      ink = Color.lerp(ink, black, 0.15)!;
    }
    return ink;
  }

  /// The company colour deep enough for white writing, whatever it is: the
  /// cards with a total.
  static Color get deep {
    var deep = Color.lerp(accent, black, 0.58)!;
    for (var i = 0; i < 12 && contrast(deep, white) < 7; i++) {
      deep = Color.lerp(deep, black, 0.15)!;
    }
    return deep;
  }

  /// Around a field or a card on a light page.
  static const Color line = Color(0xFFCBD0CD);
}

class AppRadius {
  AppRadius._();

  static const double card = 20.0;
  static const double button = 18.0;
  static const double field = 16.0;
}

/// The button at the start of the bar: back, or close.
class _BarButton extends StatelessWidget {
  const _BarButton(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 42,
    height: 42,
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.line),
    ),
    child: Icon(icon, size: 21, color: AppColors.black),
  );
}

/// The tabs of a screen: a white strip under its title, with the chosen one
/// in the company colour.
class AppTabs extends StatelessWidget implements PreferredSizeWidget {
  const AppTabs({super.key, required this.tabs, this.controller});

  final List<Widget> tabs;
  final TabController? controller;

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  Widget build(BuildContext context) => Container(
    height: 50,
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.field),
      border: Border.all(color: AppColors.line),
    ),
    child: TabBar(
      controller: controller,
      tabs: [
        for (final tab in tabs)
          tab is Tab && tab.text != null
              ? Tab(
                  height: 40,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(tab.text!),
                  ),
                )
              : tab,
      ],
    ),
  );
}

class AppTheme {
  AppTheme._();

  static ThemeData get theme {
    final base = ThemeData(useMaterial3: true, brightness: Brightness.light);

    final textTheme = GoogleFonts.ibmPlexSansArabicTextTheme(
      base.textTheme,
    ).apply(bodyColor: AppColors.black, displayColor: AppColors.black);

    final colorScheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.accent,
          brightness: Brightness.light,
        ).copyWith(
          primary: AppColors.accent,
          onPrimary: AppColors.on(AppColors.accent),
          secondary: AppColors.black,
          onSecondary: AppColors.white,
          surface: AppColors.white,
          onSurface: AppColors.black,
          error: AppColors.danger,
        );

    return base.copyWith(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppColors.white,
      textTheme: textTheme,
      splashColor: AppColors.accent.withValues(alpha: 0.08),
      highlightColor: Colors.transparent,
      appBarTheme: AppBarTheme(
        // The page goes on behind it: a title, not a band of colour.
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.black,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        toolbarHeight: 64,
        leadingWidth: 68,
        titleSpacing: 20,
        actionsPadding: const EdgeInsetsDirectional.only(end: 12),
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        titleTextStyle: GoogleFonts.ibmPlexSansArabic(
          fontSize: 21,
          fontWeight: FontWeight.w800,
          color: AppColors.black,
        ),
      ),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) =>
            const _BarButton(Icons.arrow_back_rounded),
        closeButtonIconBuilder: (_) => const _BarButton(Icons.close_rounded),
      ),
      // See [AppTabs], the strip they are in.
      tabBarTheme: TabBarThemeData(
        labelColor: AppColors.on(AppColors.accent),
        unselectedLabelColor: AppColors.midGray,
        indicator: BoxDecoration(
          color: AppColors.accent,
          borderRadius: BorderRadius.circular(12),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
        splashBorderRadius: BorderRadius.circular(12),
        labelStyle: GoogleFonts.ibmPlexSansArabic(
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: GoogleFonts.ibmPlexSansArabic(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        titleTextStyle: GoogleFonts.ibmPlexSansArabic(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: AppColors.black,
        ),
        contentTextStyle: GoogleFonts.ibmPlexSansArabic(
          fontSize: 14.5,
          height: 1.6,
          color: AppColors.black,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.white,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.white,
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.06),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        margin: EdgeInsets.zero,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.on(AppColors.accent),
          disabledBackgroundColor: AppColors.accent.withValues(alpha: 0.5),
          minimumSize: const Size.fromHeight(56),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.button),
          ),
          textStyle: GoogleFonts.ibmPlexSansArabic(
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          elevation: 0,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.accentInk,
          textStyle: GoogleFonts.ibmPlexSansArabic(fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.accentInk,
          side: BorderSide(color: AppColors.accentInk.withValues(alpha: 0.6)),
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.field),
          ),
          textStyle: GoogleFonts.ibmPlexSansArabic(fontWeight: FontWeight.w700),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: const BorderSide(color: AppColors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: BorderSide(color: AppColors.accentInk, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: const BorderSide(color: AppColors.danger, width: 1.2),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: BorderSide(color: AppColors.accentInk, width: 1.8),
        ),
        hintStyle: GoogleFonts.ibmPlexSansArabic(color: AppColors.midGray),
        labelStyle: GoogleFonts.ibmPlexSansArabic(color: AppColors.midGray),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: AppColors.white,
        selectedItemColor: AppColors.accent,
        unselectedItemColor: AppColors.midGray,
        type: BottomNavigationBarType.fixed,
        showUnselectedLabels: true,
        selectedLabelStyle: GoogleFonts.ibmPlexSansArabic(
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: GoogleFonts.ibmPlexSansArabic(fontSize: 12),
        elevation: 8,
      ),
    );
  }
}
