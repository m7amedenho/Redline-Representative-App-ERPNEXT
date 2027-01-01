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

  Future<void> _open(BuildContext context, Uri Function(String) uri) async {
    final phone = phones.length == 1
        ? phones.single
        : await showModalBottomSheet<String>(
            context: context,
            backgroundColor: AppColors.white,
            builder: (context) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final phone in phones)
                    ListTile(
                      title: Text(phone, textDirection: TextDirection.ltr),
                      onTap: () => Navigator.of(context).pop(phone),
                    ),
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
      onPressed: () => _open(context, uri),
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
