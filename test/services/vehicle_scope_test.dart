import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/services/erp_service.dart';

void main() {
  test('only vehicles explicitly assigned to the current employee qualify', () {
    const car = {'employee': 'EMP-1', 'name': 'CAR-1'};
    expect(ErpService.vehicleAssignedTo(car, 'EMP-1'), isTrue);
    expect(ErpService.vehicleAssignedTo(car, 'EMP-2'), isFalse);
    expect(ErpService.vehicleAssignedTo(car, null), isFalse);
    expect(ErpService.vehicleAssignedTo({}, ''), isFalse);
    expect(ErpService.vehicleAssignedTo({}, 'EMP-1'), isFalse);
  });
}
