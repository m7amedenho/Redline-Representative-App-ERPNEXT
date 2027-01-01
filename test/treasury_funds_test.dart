import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/local_db/sync_job_type.dart';
import 'package:red_erp/utils/treasury_funds.dart';
import 'package:red_erp/widgets/low_balance_card.dart';

SyncJob _job(
  SyncJobType type,
  Map<String, dynamic> payload, [
  SyncJobStatus status = SyncJobStatus.pending,
]) => SyncJob(
  id: 1,
  jobType: type.name,
  payload: jsonEncode(payload),
  status: status.name,
  currentStepIndex: 0,
  retryCount: 0,
  createdAt: DateTime(2027),
  updatedAt: DateTime(2027),
);

void main() {
  test('what waits on the phone counts, for its own treasury only', () {
    final jobs = [
      _job(SyncJobType.paymentEntryCreate, {'paid_to': 'A', 'paid_amount': 90}),
      _job(SyncJobType.expenseClaimPersonalCreate, {
        'account': 'A',
        'amount': 30,
      }),
      _job(SyncJobType.expenseClaimVehicleLogChain, {
        'account': 'A',
        'amount': 20,
      }, SyncJobStatus.inProgress),
      // Refused, or already counted by the server.
      _job(SyncJobType.expenseClaimPersonalCreate, {
        'account': 'A',
        'amount': 500,
      }, SyncJobStatus.failed),
      _job(SyncJobType.expenseClaimPersonalCreate, {
        'account': 'A',
        'amount': 500,
      }, SyncJobStatus.success),
      _job(SyncJobType.expenseClaimPersonalCreate, {
        'account': 'B',
        'amount': 7,
      }),
      _job(SyncJobType.salesOrderCreate, {'account': 'A', 'amount': 9}),
    ];
    expect(waitingFunds(jobs, 'A'), 40);
    expect(waitingFunds(jobs, 'B'), -7);
    expect(waitingFunds(jobs, 'C'), 0);
  });

  test('all of the balance can be spent and nothing beyond it', () {
    expect(fundsCover(100, 100), isTrue);
    expect(fundsCover(0.1 + 0.2, 0.3), isTrue);
    expect(fundsCover(100, 100.01), isFalse);
    expect(fundsCover(0, 1), isFalse);
    expect(fundsCover(-5, 1), isFalse);
  });

  test('the server refusal is recognised', () {
    expect(isLowBalance('عفوًا، الرصيد لا يسمح. رصيد الخزنة'), isTrue);
    expect(isLowBalance('هذه الخزينة غير مخصصة لك'), isFalse);
    expect(isLowBalance(null), isFalse);
  });

  testWidgets('the card says what is missing and offers another treasury', (
    tester,
  ) async {
    // The drawing never rests, so nothing would settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    bool? another;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () async => another = await showLowBalance(
                context,
                treasury: 'نقدي',
                amount: 1500,
                balance: 1200,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('عفوًا، الرصيد لا يسمح'), findsOneWidget);
    expect(find.text('1,200.00'), findsOneWidget);
    expect(find.text('300.00'), findsOneWidget);
    await tester.tap(find.text('اختيار خزنة أخرى'));
    await tester.pumpAndSettle();
    expect(another, isTrue);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعديل المبلغ'));
    await tester.pumpAndSettle();
    expect(another, isFalse);
  });
}
