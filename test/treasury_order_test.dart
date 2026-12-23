import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/screens/treasury_screen.dart';

void main() {
  TreasuryInfo t(String name) => TreasuryInfo(name: name, treasuryName: name);
  List<String> order(List<String> names, Map<String, num> balances) =>
      fundedTreasuriesFirst(
        names.map(t).toList(),
        balances,
      ).map((t) => t.name).toList();

  test('funded treasuries lead, largest balance first', () {
    expect(
      order(
        ['bank', 'wallet', 'cash', 'other'],
        {'bank': 0, 'wallet': 50, 'cash': 900, 'other': -20},
      ),
      ['cash', 'wallet', 'bank', 'other'],
    );
  });

  test('without money or balances the server order stays', () {
    expect(order(['b', 'a', 'c'], {}), ['b', 'a', 'c']);
    expect(order(['b', 'a', 'c'], {'a': 0.001, 'c': -5}), ['b', 'a', 'c']);
  });

  test('equal balances keep the server order', () {
    expect(order(['z', 'b', 'a'], {'b': 10, 'a': 10}), ['b', 'a', 'z']);
  });
}
