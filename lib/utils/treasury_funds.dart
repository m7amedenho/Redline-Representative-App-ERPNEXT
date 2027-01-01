import 'dart:convert';

import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import '../services/auth_service.dart';

/// What the expenses and receipts still waiting on this phone will change in
/// the treasury of [account], which the server's balance does not show yet.
num waitingFunds(Iterable<SyncJob> jobs, String account) {
  num change = 0;
  for (final job in jobs) {
    // A stopped job may never be sent, so nothing is built on it.
    if (job.status != SyncJobStatus.pending.name &&
        job.status != SyncJobStatus.inProgress.name) {
      continue;
    }
    final isExpense =
        job.jobType == SyncJobType.expenseClaimPersonalCreate.name ||
        job.jobType == SyncJobType.expenseClaimVehicleLogChain.name;
    if (!isExpense && job.jobType != SyncJobType.paymentEntryCreate.name) {
      continue;
    }
    final data = jsonDecode(job.payload);
    if (data is! Map) continue;
    final amount = data[isExpense ? 'amount' : 'paid_amount'];
    if (amount is! num || data[isExpense ? 'account' : 'paid_to'] != account) {
      continue;
    }
    change += isExpense ? -amount : amount;
  }
  return change;
}

Future<num> waitingFundsNow(String account) async {
  final db = AppDatabase.instance;
  return waitingFunds(
    await db.jobsOf(await AuthService.owners()).get(),
    account,
  );
}

/// Compared as shown, to two decimals, so a rounding leftover refuses nothing.
bool fundsCover(num balance, num amount) => amount - balance < 0.005;
