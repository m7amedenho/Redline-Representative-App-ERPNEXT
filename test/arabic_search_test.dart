import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/arabic_search.dart';

void main() {
  test('spelling and spaces do not hide a name', () {
    const names = {
      'أبو حمدى': [
        'ابوحمدي',
        'ابو حمدي',
        'أبوحمدى',
        'حمدي',
        'أ',
        'ا',
        'حمدي ابو',
      ],
      'ابوحمدى': ['أبو حمدي', 'ابو حمدى'],
      'عبد الرحمن فؤاد': ['عبدالرحمن', 'عبد الرحمن', 'فواد', 'فؤاد عبد'],
      'عبدالله هبة': ['عبد الله', 'هبه', 'عبداللة'],
      'إسلام رائد': ['اسلام', 'أسلام', 'رايد'],
      'مُحَمَّد عـلي': ['محمد علي', 'محمد على'],
      'مشتل/احمد ٢٠٢٦': ['مشتل احمد', '2026', 'احمد مشتل'],
    };
    names.forEach((name, queries) {
      for (final query in queries) {
        expect(arabicMatches(name, query), isTrue, reason: '$query -> $name');
      }
    });
    expect(arabicMatches('أبو حمدى', 'ابو زيد'), isFalse);
    expect(arabicMatches('سعيد', ''), isTrue);
  });

  test('the closest names come first', () {
    expect(
      arabicSearch(
        ['سيد ناصر', 'محمد أحمد', 'أحمد سامح', 'سامح'],
        'احمد',
        (s) => s,
      ),
      ['أحمد سامح', 'محمد أحمد'],
    );
    expect(arabicSearch(['هانى', 'سامح', 'أمير'], 'ا', (s) => s), [
      'أمير',
      'هانى',
      'سامح',
    ]);
    expect(arabicSearch(['ب', 'ا'], ' ', (s) => s), ['ب', 'ا']);
  });

  test('the server filter tolerates the same letters', () {
    expect(arabicLike('ابوحمدي'), '%_ب_%حمد_%');
    expect(arabicLike(' سيد  على '), '%س_د%عل_%');
    expect(arabicLike('50%'), '%50%');
  });
}
