import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/display_name.dart';

void main() {
  test('blank placeholder author never renders underscores', () {
    expect(normalizeDisplayName('___'), 'مستخدم النظام');
    expect(normalizeDisplayName('  '), 'مستخدم النظام');
  });

  test('resolved full name is preferred', () {
    expect(
      commentAuthorLabel(
        rawAuthor: 'user@example.com',
        resolvedName: 'أحمد سامح',
      ),
      'أحمد سامح',
    );
  });
}
