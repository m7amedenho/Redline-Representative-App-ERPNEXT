import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/erp_service.dart';

void main() {
  test('mergeSalesOrderCommercialTerms preserves all commercial terms', () {
    final draft = <String, dynamic>{'customer': 'CUST-1', 'items': <dynamic>[]};
    final order = <String, dynamic>{
      'payment_terms_template': '30 Days',
      'payment_schedule': [
        {'payment_term': '30 Days', 'invoice_portion': 100},
      ],
      'tc_name': 'Standard Terms',
      'terms': '<p>Delivery within 3 days</p>',
    };

    final merged = ErpService.mergeSalesOrderCommercialTerms(draft, order);

    expect(merged['payment_terms_template'], '30 Days');
    expect(merged['payment_schedule'], order['payment_schedule']);
    expect(merged['tc_name'], 'Standard Terms');
    expect(merged['terms'], '<p>Delivery within 3 days</p>');
  });

  test(
    'mergeSalesOrderCommercialTerms does not insert empty source values',
    () {
      final merged = ErpService.mergeSalesOrderCommercialTerms(
        {'terms': 'invoice default'},
        {'terms': '', 'payment_schedule': <dynamic>[]},
      );

      expect(merged['terms'], 'invoice default');
      expect(merged.containsKey('payment_schedule'), isFalse);
    },
  );
}
