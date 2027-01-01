import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import '../utils/phone.dart';

/// Calls the customer or opens a WhatsApp chat with [message] typed in it;
/// the user still sends it. Nothing is shown when no number is known.
class ContactButtons extends StatelessWidget {
  const ContactButtons({required this.phones, this.message = '', super.key});

  /// As [dialable] gives them.
  final List<String> phones;
  final String message;

  Future<void> _open(
    BuildContext context,
    IconData icon,
    Color color,
    Uri Function(String) uri,
  ) async {
    final phone = phones.length == 1
        ? phones.single
        : await showModalBottomSheet<String>(
            context: context,
            backgroundColor: AppColors.white,
            builder: (context) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 18, 16, 6),
                    child: Text(
                      'اختر الرقم',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  for (final (i, phone) in phones.indexed)
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: color.withValues(alpha: 0.1),
                        child: Icon(icon, size: 20, color: color),
                      ),
                      title: Text(
                        localPhone(phone),
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(switch (i) {
                        0 => 'الرقم الأول',
                        1 => 'الرقم الثاني',
                        _ => 'رقم آخر',
                      }),
                      onTap: () => Navigator.of(context).pop(phone),
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
    if (phone == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(
        uri(phone),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // Said below.
    }
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text('تعذر فتح التطبيق المطلوب على الهاتف.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (phones.isEmpty) return const SizedBox.shrink();
    Widget button(
      String label,
      IconData icon,
      Color color,
      Uri Function(String) uri,
    ) => TextButton.icon(
      onPressed: () => _open(context, icon, color, uri),
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    );
    return Wrap(
      children: [
        button('اتصال', Icons.call_rounded, AppColors.black, callUri),
        button(
          'واتساب',
          Icons.chat_rounded,
          AppColors.success,
          (phone) => whatsappUri(phone, message),
        ),
      ],
    );
  }
}
