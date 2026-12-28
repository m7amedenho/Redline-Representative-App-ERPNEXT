import 'package:flutter/material.dart';

import '../services/prefetch_service.dart';
import '../theme/app_theme.dart';
import '../utils/companies.dart';

/// The choice of company in the account screen. Nothing at all for a user
/// with one company.
class CompanySetting extends StatelessWidget {
  const CompanySetting({super.key});

  Future<void> _choose(BuildContext context) async {
    final companies = Companies.instance;
    final name = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.white,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            for (final name in companies.names)
              ListTile(
                title: Text(name),
                trailing: name == companies.current
                    ? Icon(Icons.check_rounded, color: AppColors.accent)
                    : null,
                onTap: () => Navigator.of(context).pop(name),
              ),
          ],
        ),
      ),
    );
    if (name == null || name == companies.current) return;
    await companies.pick(name);
    // Saves the new company's lists for offline use.
    await PrefetchService.warmCachesOnce();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Companies.instance,
    builder: (context, _) {
      final companies = Companies.instance;
      if (companies.names.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Material(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.card),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: Icon(Icons.business_rounded, color: AppColors.accent),
            title: const Text(
              'الشركة',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            subtitle: Text(
              companies.current ?? 'اختر الشركة',
              style: const TextStyle(color: AppColors.midGray, fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_left_rounded),
            onTap: () => _choose(context),
          ),
        ),
      );
    },
  );
}
