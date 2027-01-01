import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/auth_service.dart';
import '../services/site_settings.dart';
import '../theme/app_theme.dart';
import '../widgets/app_logo.dart';

/// The company's logo alone, with no name or greeting, before the app opens;
/// REDLINE's own mark until a company is known.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _runIntro();
  }

  /// Only decides where to go next — no silent login here. Whether there's
  /// a stored session or not, the user always lands on a screen that
  /// requires an explicit action (fingerprint tap or typed password) before
  /// reaching Home; see AuthScreen for that logic. This is a deliberate
  /// security choice, not a placeholder — the app must never open straight
  /// into Home without the user actively confirming it's them.
  Future<void> _runIntro() async {
    await _controller.forward();
    await Future.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;

    final hasStoredSession = await AuthService.hasStoredSession();
    if (!mounted) return;

    context.go(hasStoredSession ? '/auth' : '/onboarding');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Company logos are made for white paper and are shown without a frame,
    // so the whole screen is white for them; REDLINE's own stays on black.
    final onWhite = SiteSettings.instance.identity.logo != null;
    return Scaffold(
      backgroundColor: onWhite ? AppColors.white : AppColors.black,
      body: Center(
        child: FadeTransition(
          opacity: CurvedAnimation(parent: _controller, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.85, end: 1).animate(
              CurvedAnimation(parent: _controller, curve: Curves.easeOutBack),
            ),
            child: const AppLogo(size: 150),
          ),
        ),
      ),
    );
  }
}
