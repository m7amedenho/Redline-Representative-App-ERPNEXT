import 'package:flutter/material.dart';

import '../services/site_settings.dart';

/// The logo of the company this site belongs to, from the copy stored on the
/// phone; REDLINE's own mark until the site sends one. Drawn as it is, with
/// no frame or background, so a company logo belongs on a white surface.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 40});

  /// The height. A wide company logo may take up to twice that in width.
  final double size;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: SiteSettings.instance,
      builder: (context, _) {
        final redline = Image.asset(
          'assets/Icons/web/icon-512.png',
          width: size,
          height: size,
        );
        final logo = SiteSettings.instance.identity.logo;
        if (logo == null) return redline;
        return ConstrainedBox(
          constraints: BoxConstraints(maxWidth: size * 2),
          child: Image.memory(
            logo,
            height: size,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => redline,
          ),
        );
      },
    );
  }
}
