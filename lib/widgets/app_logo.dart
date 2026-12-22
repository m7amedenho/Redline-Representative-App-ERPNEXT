import 'package:flutter/material.dart';

import '../services/site_settings.dart';
import '../theme/app_theme.dart';

/// The logo of the company this site belongs to, from the copy stored on the
/// phone. A plain icon until the site sends one: the app carries no logo.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 40, this.color});

  final double size;

  /// Colour of the plain icon only; a company's logo keeps its own colours.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: SiteSettings.instance,
      builder: (context, _) {
        final icon = Icon(
          Icons.business_center_rounded,
          size: size,
          color: color ?? Theme.of(context).colorScheme.primary,
        );
        final logo = SiteSettings.instance.identity.logo;
        if (logo == null) return icon;
        final image = Image.memory(
          logo,
          width: size,
          height: size,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => icon,
        );
        if (color == null) return image;
        // On a dark surface: company logos are made for white paper.
        return Container(
          padding: EdgeInsets.all(size * 0.12),
          decoration: BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(size * 0.25),
          ),
          child: image,
        );
      },
    );
  }
}
