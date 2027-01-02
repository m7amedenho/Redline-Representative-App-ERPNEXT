import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:red_erp/local_db/app_database.dart';
import 'package:red_erp/screens/account_screen.dart';
import 'package:red_erp/screens/all_sales_orders_screen.dart';
import 'package:red_erp/screens/customer_registration_screen.dart';
import 'package:red_erp/screens/customer_visits_screen.dart';
import 'package:red_erp/screens/customers_screen.dart';
import 'package:red_erp/screens/document_detail_screen.dart';
import 'package:red_erp/screens/due_invoices_screen.dart';
import 'package:red_erp/screens/expenses_screen.dart';
import 'package:red_erp/screens/issues_screen.dart';
import 'package:red_erp/screens/late_orders_screen.dart';
import 'package:red_erp/screens/material_request_screen.dart';
import 'package:red_erp/screens/payment_entry_screen.dart';
import 'package:red_erp/screens/pending_approvals_screen.dart';
import 'package:red_erp/screens/sales_invoice_screen.dart';
import 'package:red_erp/screens/sales_order_screen.dart';
import 'package:red_erp/screens/stock_balance_screen.dart';
import 'package:red_erp/screens/stock_movement_screen.dart';
import 'package:red_erp/screens/team_dashboard_screen.dart';
import 'package:red_erp/screens/team_member_screen.dart';
import 'package:red_erp/screens/vehicles_screen.dart';
import 'package:red_erp/services/auth_service.dart';
import 'package:red_erp/services/cache_service.dart';
import 'package:red_erp/services/erp_service.dart';
import 'package:red_erp/services/secure_store.dart';
import 'package:red_erp/services/sync_status_service.dart';
import 'package:red_erp/theme/app_theme.dart';
import 'package:red_erp/utils/app_version.dart';
import 'package:red_erp/widgets/approval_path.dart';
import 'package:red_erp/widgets/form_parts.dart';
import 'package:red_erp/widgets/late_order.dart';
import 'package:red_erp/widgets/log_visit_prompt.dart';
import 'package:red_erp/widgets/rating_card.dart';
import 'package:red_erp/widgets/rep_face.dart';
import 'package:red_erp/widgets/search_picker.dart';
import 'package:red_erp/widgets/swipe_to_confirm_button.dart';
import 'package:red_erp/widgets/team_parts.dart';
import 'package:red_erp/widgets/update_gate.dart';
import 'package:red_erp/widgets/visit_map.dart';

class _Store implements SecureStore {
  final values = <String, String>{
    'red_erp_domain': 'https://example.test',
    'red_erp_access_token': 'x',
  };
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Approved meanwhile, so it waits for nobody.
bool _invoiceApproved = false;

class _Server implements HttpClientAdapter {
  _Server({this.down = false, this.old = false});
  final bool down;

  /// Without the team's details.
  final bool old;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (down) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'no network',
      );
    }
    if (old && options.uri.path.contains('mobile_team_details')) {
      return ResponseBody.fromString(
        jsonEncode({'exception': 'Failed to get method'}),
        417,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(_answer(options.uri)),
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  Object? _answer(Uri uri) {
    final path = Uri.decodeFull(uri.path);
    final asked = Uri.decodeFull(uri.query);
    if (path.endsWith('/Workflow')) {
      return {
        'data': [
          if (asked.contains('Sales') || asked.contains('Customer'))
            if (!asked.contains('Order')) {'name': 'WF'},
        ],
      };
    }
    if (path.endsWith('/Workflow/WF')) return {'data': _workflow};
    if (path.endsWith('/Sales Invoice/INV-1')) return {'data': _invoice};
    const memo = {
      'doctype': 'Issue',
      'name': 'ISS-1',
      'subject': 'تأخر تسليم البذور',
      'customer': 'CUST-9',
      'customer_name': 'محل النور',
      'status': 'Open',
      'priority': 'High',
      'owner': 'rep@example.test',
      'custom_writer': 'أحمد سامي',
      'custom_skip_region_manager': 1,
      'docstatus': 0,
    };
    if (path.endsWith('/Issue/ISS-1')) return {'data': memo};
    if (path.endsWith('/Issue')) {
      return {
        'data': [memo],
      };
    }
    if (path.endsWith('/Expense Claim/EXP-1')) {
      return {
        'data': {
          'doctype': 'Expense Claim',
          'name': 'EXP-1',
          'docstatus': 1,
          'status': 'Paid',
          'employee_name': 'أحمد سامي',
          'posting_date': '2027-01-02',
          'creation': '2027-01-02 09:15:30.123',
          'mode_of_payment': 'خزينة المندوب',
          'remark': 'تموين السيارة قبل خط السير',
          'company': 'بذور',
          'vehicle_log': 'VL-1',
          'expense_approver': 'boss@example.test',
          'grand_total': 300,
          'expenses': [
            {
              'expense_type': 'بنزين',
              'amount': 300,
              'expense_date': '2027-01-02',
            },
          ],
        },
      };
    }
    if (path.endsWith('late_orders.late')) return {'message': _late};
    if (path.endsWith('/Sales Order/SO-1')) {
      return {
        'data': {..._invoice, ..._late.first, 'doctype': 'Sales Order'},
      };
    }
    if (path.endsWith('/Sales Order')) return {'data': _late};
    if (path.endsWith('document_path.path')) {
      String ago(int minutes) =>
          '${DateTime.now().subtract(Duration(minutes: minutes))}';
      return {
        'message': {
          'moves': [
            {
              'from': 'مسودة',
              'to': 'في انتظار مدير المنطقة',
              'by': 'أحمد سامي',
              'at': ago(185),
            },
          ],
          'holders': ['كريم علي'],
          'ahead': {
            'في انتظار الحسابات': ['محمود حسن'],
          },
          'pictures': {'كريم علي': _face},
        },
      };
    }
    if (path.endsWith('get_transitions')) {
      return {
        'message': [
          for (final action in ['موافقة المنطقة', 'رفض الفاتورة', 'طلب تعديل'])
            {
              'action': action,
              'state': 'في انتظار مدير المنطقة',
              'next_state': 'x',
            },
        ],
      };
    }
    if (path.endsWith('field_operations.due')) {
      return {
        'message': [
          {
            'name': 'INV-1',
            'customer': 'C-1',
            'customerLabel': 'محل النور',
            'dueDate': '2026-12-30',
            'outstandingAmount': 4200,
            'currency': 'EGP',
            'territory': 'خط ١',
            'summaryOnly': false,
          },
        ],
      };
    }
    if (path.endsWith('/Comment')) {
      return {
        'data': [
          {
            'name': 'c1',
            'content': '<p>يُرجى مراجعة السعر</p>',
            'comment_by': 'مدير الحسابات',
            'comment_email': null,
            'creation': '2026-12-30 10:00:00',
          },
        ],
      };
    }
    if (path.endsWith('/Sales Invoice')) {
      return {
        'data': [
          if (!_invoiceApproved)
            {
              'name': 'INV-1',
              'customer_name': 'محل النور',
              'grand_total': 4200,
              'due_date': '2027-01-30',
              'workflow_state': 'في انتظار مدير المنطقة',
            },
        ],
      };
    }
    if (path.endsWith('/Customer')) {
      return {
        'data': [
          {
            'name': 'C-1',
            'customer_name': 'محل السلام',
            'custom_رقم_الهاتف': '01000000001',
            'custom_رقم_الهاتف_اخر': '01100000002',
            'workflow_state': 'في انتظار مدير المنطقة',
          },
        ],
      };
    }
    if (path.endsWith('mobile_team_details.overview')) {
      return {'message': _team};
    }
    if (path.endsWith('mobile_team.dashboard')) {
      return {
        'message': {
          'currency': 'EGP',
          'reps': [
            for (final rep in _team['reps'] as List)
              {
                for (final key in const [
                  'sales_person',
                  'label',
                  'achieved',
                  'target',
                  'expenses',
                  'collections',
                  'debt',
                  'visit_count',
                  'in_flight_count',
                ])
                  key: (rep as Map)[key],
              },
          ],
        },
      };
    }
    if (path.endsWith('mobile_team_details.member')) {
      return {'message': _member};
    }
    if (path.endsWith('field_operations.collection_draft')) {
      return {
        'message': {'company': 'C', 'paid_from': 'Debtors', 'party': 'C-1'},
      };
    }
    if (path.endsWith('site_features')) {
      return {
        'message': {'field_operations': true},
      };
    }
    if (path.endsWith('field_operations.references')) {
      return {
        'message': [
          for (final (name, amount, due) in const [
            ('INV-7', 1000, '2026-12-01'),
            ('INV-9', 2500, '2099-01-01'),
          ])
            {
              'voucher_type': 'Sales Invoice',
              'voucher_no': name,
              'outstanding_amount': amount,
              'due_date': due,
            },
        ],
      };
    }
    if (path.endsWith('mobile_activity.report')) {
      return {'message': _activity};
    }
    if (path.endsWith('mobile_activity.due_visits')) {
      return {
        'message': [
          {
            'name': 'R1',
            'label': 'مندوب أول',
            'customers': [
              {
                'name': 'C-2',
                'label': 'محل النور',
                'days': null,
                'territory': 'خط ١',
              },
              {
                'name': 'C-1',
                'label': 'محل السلام',
                'days': 41,
                'territory': 'خط ٢',
              },
            ],
          },
        ],
      };
    }
    if (path.endsWith('mobile_team.stock_balance')) {
      return {
        'message': [
          for (final (code, name, store, qty, lots) in const [
            ('I1', 'خيار هجين 1000 بذرة', 'سيارة ١', 12.0, true),
            ('I2', 'طماطم هجين 1000 بذرة', 'سيارة ١', 3.5, false),
            ('I3', 'في الطريق', 'طريق', 9.0, false),
            ('I2', 'طماطم هجين 1000 بذرة', _teamCar, 20.0, false),
            ('I4', 'فلفل هجين 1000 بذرة', _teamCar, 6.0, true),
          ])
            if (_manager || store != _teamCar)
              {
                'item_code': code,
                'item_name': name,
                'warehouse': store,
                'qty': qty,
                'uom': 'عبوة',
                'has_batch_no': lots,
                'has_serial_no': false,
              },
        ],
      };
    }
    if (path.endsWith('visit_types')) {
      return {
        'message': ['متابعة', 'تنشيط', 'تجارب', 'تحصيل', 'بيع'],
      };
    }
    if (path.endsWith('mobile_team.stock_totals')) {
      return {
        'message': {'incoming': 12, 'outgoing': 4, 'balance': 8},
      };
    }
    const person = {
      'name': 'R1',
      'custom_car_warehouse': 'سيارة ١',
      'custom_transit_warehouse': 'طريق',
    };
    if (path.endsWith('/Sales Person')) {
      return {
        'data': [person],
      };
    }
    if (path.endsWith('/Sales Person/R1')) return {'data': person};
    if (path.endsWith('/Employee')) {
      return {
        'data': [
          {'name': 'E1'},
        ],
      };
    }
    if (path.endsWith('/Warehouse')) {
      return {
        'data': [
          {'name': 'سيارة ١', 'warehouse_name': 'سيارة ١'},
        ],
      };
    }
    if (path.endsWith('/Item')) {
      return {
        'data': [
          {'name': 'I1', 'item_name': 'خيار هجين 1000 بذرة'},
        ],
      };
    }
    if (path.endsWith('/Stock Ledger Entry')) {
      return {
        'data': [
          for (final (day, kind, qty, after) in const [
            ('2026-12-30', 'Sales Invoice', -4.0, 8.0),
            ('2026-12-29', 'Stock Entry', 12.0, 12.0),
          ])
            {
              'item_code': 'I1',
              'warehouse': 'سيارة ١',
              'posting_date': day,
              'posting_time': '10:15:00',
              'stock_uom': 'عبوة',
              'actual_qty': qty,
              'qty_after_transaction': after,
              'voucher_type': kind,
              'voucher_no': 'D-$day',
            },
        ],
      };
    }
    if (path.endsWith('/Vehicle')) {
      return {
        'data': [
          {
            'name': 'أ ب ج 123',
            'license_plate': 'أ ب ج 123',
            'make': 'شيفروليه',
            'model': 'دبابة',
            'employee': 'E1',
            'last_odometer': 45200,
          },
        ],
      };
    }
    if (path.endsWith('/Vehicle Log')) {
      return {
        'data': [
          {
            'name': 'VL-1',
            'date': '2026-12-28',
            'odometer': 45200,
            'fuel_qty': 20,
            'price': 15,
          },
        ],
      };
    }
    if (path.endsWith('/Expense Claim')) {
      return {
        'data': [
          for (final (name, type, log, amount, note) in const [
            ('EX-1', 'زيت', null, 450, 'السيارة: أ ب ج 123 - تغيير زيت'),
            ('EX-2', 'بنزين', 'VL-1', 300, null),
            ('EX-3', 'وجبات', null, 90, null),
          ])
            {
              'name': name,
              'posting_date': '2026-12-30',
              'grand_total': amount,
              'total_claimed_amount': amount,
              'vehicle_log': log,
              'remark': note,
              'docstatus': 1,
              'status': 'Paid',
              'expense_type': type,
            },
        ],
      };
    }
    return {'message': {}, 'data': []};
  }

  @override
  void close({bool force = false}) {}
}

const _workflow = <String, dynamic>{
  'name': 'WF',
  'states': [
    {'state': 'مسودة'},
    {'state': 'في انتظار مدير المنطقة'},
    {'state': 'في انتظار الحسابات'},
    {'state': 'معتمد'},
  ],
  'transitions': [
    {
      'state': 'مسودة',
      'allowed': 'WF - Region Manager',
      'next_state': 'في انتظار مدير المنطقة',
    },
    {
      'state': 'في انتظار مدير المنطقة',
      'allowed': 'WF - Region Manager',
      'next_state': 'في انتظار الحسابات',
    },
    {
      'state': 'في انتظار الحسابات',
      'allowed': 'WF - Accounts Manager',
      'next_state': 'معتمد',
    },
    {'state': 'معتمد', 'allowed': 'WF - Region Manager', 'next_state': 'مسودة'},
  ],
};

/// A drawing in place of somebody's picture.
const _face =
    'iVBORw0KGgoAAAANSUhEUgAAAHAAAABwCAIAAABJgmMcAAACZklEQVR4nO3csU0EMRCFYZ'
    '9FC3RzLRCTkSIhIgpxhFYiICEjJqABJ9RCE0iESCB2/XtmbL+Xgs6eT897t3uC0/P7R1K4'
    'ZPC1FIHyUUPhCBSOQOEIFI5A4QgUjkDhCBSOQOEIFI5A4VykwCn317/96OHxNYXMKeDju/'
    'K7Y3zZQKBlj2NY2TyHZiJeYZKGFhrCt6rODS0dauVbVU/Q0m1yR1M30NJ5Zi9TH9BiMq2L'
    'qQNoMZzT3jTKx6ZpYg1azCtjvKIpaHF6o7BcV0cejkCHBS2uNzBmq6uhcAQ6JmgJ8GzNZg'
    '9qKByBwhEoHIEO/hXI+fMtmadeXs3Z0LOHpvG6OvJwBApHoHAECkegcAQKR6BwBDoyaDW8'
    'Y/FaVw2FI1A4Ah0ctJpfRo1XVEPHB62GlbE/EGroFKDVpDguH3vdGlo7T+t1E6EjPxFo7V'
    'Yir3r6N7R2mNxR0x800fP7akb58+76rdD4Za87ZZSGIiJBNKM0tKWqcSgjgv4w+kM2mmNo'
    '0PhqY1xD54hA4QgUjkDXeFPanl7+82t3tzcpWPz/icsuwfi+zqAb4RhK1gd06+MYQdYadL'
    'Oi9GK1A908KO1Z8yKayWoP3Ru6BaC0rGpeTTN13lWvhm4hKQ2qmpfVTH32mZfV7LTbvLJm'
    'jz3nxTXxnWOg42qy+2dAR9cEpwBA59CkZtETezitoDPVE5moCXQ+zfa5dOThHAedtZ6N0x'
    '0EnVuzZUYdeTgCDQC6wnk/PKkaCmc36Dr1PDavGgpHoK6gq533A1OroXAECkegfqBrXkD3'
    'zq6GwhEoHIHCESgcgcIRKByBJjZfJIK/S/Zbl4AAAAAASUVORK5CYII=';

String _daysAgo(int days) => DateTime.now()
    .subtract(Duration(days: days))
    .toIso8601String()
    .split('T')
    .first;

final _late = [
  for (final (name, customer, rep, days, total) in const [
    ('SO-1', 'محل النور', 'أحمد سامي', 9, 4200),
    ('SO-2', 'مزرعة الأمل', 'أحمد سامي', 4, 12500),
    ('SO-3', 'شركة الوادي', 'خالد فتحي', 1, 860),
  ])
    {
      'name': name,
      'customer': 'C-1',
      'customer_name': customer,
      'rep': rep,
      'docstatus': 1,
      'status': 'To Deliver and Bill',
      'workflow_state': 'معتمد',
      'per_delivered': 0,
      'skip_delivery_note': 0,
      'delivery_date': _daysAgo(days),
      'grand_total': total,
      'modified': '2026-12-30 10:00:00',
      'phones': ['01000000001', '01100000002'],
      'invoice': null,
    },
];

const _invoice = <String, dynamic>{
  'doctype': 'Sales Invoice',
  'name': 'INV-1',
  'docstatus': 0,
  'customer': 'C-1',
  'customer_name': 'محل النور',
  'posting_date': '2026-12-30',
  'due_date': '2027-01-30',
  'custom_رقم_الفاتورة_الورقية': '77',
  'territory': 'خط ١',
  'selling_price_list': 'البيع',
  'remarks': 'تسليم صباحي',
  'workflow_state': 'في انتظار مدير المنطقة',
  'net_total': 4200,
  'grand_total': 4200,
  'currency': 'EGP',
  'items': [
    {
      'item_code': 'I1',
      'item_name': 'مبيد أ',
      'qty': 42,
      'rate': 100,
      'amount': 4200,
      'batch_no': 'B-1',
    },
  ],
  'sales_team': [
    {'sales_person': 'مندوب أول', 'allocated_percentage': 100},
  ],
};
final _now = DateTime.now();
String _at(int daysAgo, int hour) =>
    '${DateTime(_now.year, _now.month, _now.day - daysAgo, hour, 15)}';
final _days = [
  for (var i = 0; i < 20; i++)
    {
      'date': '2026-12-${'${i + 1}'.padLeft(2, '0')}',
      'sales': (i * 37 % 11) * 900,
      'collections': (i * 23 % 7) * 1100,
      'visits': i * 13 % 9,
    },
];
const _ranks = <String, dynamic>{
  'items': [
    {'code': 'I1', 'label': 'مبيد أ', 'uom': 'عبوة', 'qty': 40, 'amount': 9000},
    {'code': 'I2', 'label': 'سماد ب', 'uom': 'لتر', 'qty': 2.5, 'amount': 800},
  ],
  'buyers': [
    {'name': 'C-1', 'label': 'محل السلام', 'amount': 12000, 'invoices': 3},
  ],
  'debtors': [
    {
      'name': 'C-1',
      'label': 'محل السلام',
      'amount': 30000,
      'overdue': 8000,
      'days': 45,
    },
    {
      'name': 'C-2',
      'label': 'محل النور',
      'amount': 9000,
      'overdue': 0,
      'days': null,
    },
  ],
};
final _team = <String, dynamic>{
  'currency': 'EGP',
  'now': '$_now',
  'days': _days,
  ..._ranks,
  'reps': [
    {
      'sales_person': 'R1',
      'label': 'مندوب أول',
      'picture': base64Encode(
        File('assets/Icons/web/icon-512.png').readAsBytesSync(),
      ),
      'achieved': 86000,
      'target': 90000,
      'expenses': 1200,
      'collections': 54000,
      'debt': 140000,
      'visit_count': 42,
      'in_flight_count': 2,
      'invoices': 18,
      'returned': 1500,
      'last_sales': 70000,
      'last_collections': 60000,
      'overdue': 0,
      'overdue_customers': 0,
      'customers': 35,
      'new_customers': 2,
      'visits_today': 4,
      'first_today': _at(0, 9),
      'last_visit': {
        'at': _at(0, 9),
        'customer': 'محل السلام',
        'territory': 'خط ١',
      },
      'cash': 9500,
      'phone': '01000000000',
      'position': 'مندوب مبيعات',
    },
    {
      'sales_person': 'R2',
      'label': 'مندوب ثان',
      'achieved': 9000,
      'target': null,
      'expenses': 300,
      'collections': 64000,
      'debt': 80000,
      'visit_count': 6,
      'in_flight_count': 0,
      'invoices': 3,
      'returned': 0,
      'last_sales': 20000,
      'last_collections': 0,
      'overdue': 22000,
      'overdue_customers': 4,
      'customers': 20,
      'new_customers': 0,
      'visits_today': 0,
      'first_today': null,
      'last_visit': {
        'at': _at(4, 11),
        'customer': 'محل النور',
        'territory': 'خط ٢',
      },
      'cash': null,
      'phone': null,
      'position': null,
    },
  ],
};
final _member = <String, dynamic>{
  'sales_person': 'R1',
  'label': 'مندوب أول',
  'email': 'rep1@example.test',
  'lines': ['خط ١'],
  'car': 'سيارة ١',
  'currency': 'EGP',
  'days': _days,
  ..._ranks,
  'stock': [
    {'code': 'I1', 'label': 'مبيد أ', 'uom': 'عبوة', 'qty': 12},
  ],
  'expense_types': [
    {'label': 'بنزين', 'amount': 1200},
  ],
  'visit_types': [
    {'label': 'بيع', 'count': 30},
    {'label': 'تحصيل', 'count': 12},
  ],
  'pending': [
    {
      'doctype': 'Sales Invoice',
      'name': 'INV-5',
      'label': 'محل السلام',
      'amount': 2500,
      'at': _at(1, 12),
      'state': 'في انتظار مدير المنطقة',
    },
  ],
};

final _activity = <String, dynamic>{
  'from_date': '2026-12-30',
  'to_date': '2026-12-30',
  'currency': 'EGP',
  'visit_types': ['متابعة', 'بيع', 'تحصيل'],
  'choices': [
    {'name': 'R1', 'label': 'مندوب أول'},
  ],
  'reps': [
    {
      'name': 'R1',
      'label': 'مندوب أول',
      'visits': 3,
      'customers': 3,
      'types': {'بيع': 1},
      'collections': 1500,
      'sales': 4200,
    },
  ],
  'visits': [
    for (final (i, type) in const ['بيع، تحصيل', 'متابعة', 'تحصيل'].indexed)
      {
        'name': 'V$i',
        'sales_person': 'R1',
        'customer': 'C-$i',
        'customer_name': ['محل السلام', 'محل النور', 'مشتل الوادي'][i],
        'visit_datetime': '2026-12-30 1$i:20:00',
        'visit_type': type,
        'territory': 'خط ١',
        'phone': '01000000000',
        'point': [
          [30.030, 30.970],
          [30.046, 30.990],
          [30.038, 31.012],
        ][i],
        'notes': i == 1 ? 'طلب عينات من الخيار للموسم القادم' : null,
      },
  ],
  'collections': [],
  'sales': [],
};

class _Play extends AppUpdates {
  int stores = 0;
  @override
  Future<void> openStore() async => stores++;
}

/// Run with `--dart-define=SHOTS=folder` to look at the screens.
const _shots = String.fromEnvironment('SHOTS');

var _fontsLoaded = false;

/// Whether stock is asked for by somebody with a team.
var _manager = false;
const _teamCar = 'مخزن سيارة - خالد فتحي - REDT';

void main() {
  final key = GlobalKey();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    SyncStatusService.disableBackgroundWorkForTests = true;
  });
  setUp(() => AppColors.accent = const Color(0xFF038231));
  tearDown(() => AppColors.accent = AppColors.redline);

  Future<void> settle(WidgetTester tester, [int times = 15]) async {
    for (var i = 0; i < times; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(
    WidgetTester tester,
    Widget screen, {
    double text = 1,
    Size size = const Size(360, 800),
    bool down = false,
    bool old = false,
  }) async {
    // The real letters: the test ones are far wider than what people see.
    if (!_fontsLoaded) {
      _fontsLoaded = true;
      await tester.runAsync(() async {
        Future<void> load(String family, String path) async {
          final bytes = ByteData.sublistView(File(path).readAsBytesSync());
          await (FontLoader(family)..addFont(Future.value(bytes))).load();
        }

        await load(
          'MaterialIcons',
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
              'material_fonts/MaterialIcons-Regular.otf',
        );
        for (final style in ['regular', '500', '600', '700', '800']) {
          await load(
            'IBMPlexSansArabic_$style',
            'assets/fonts/IBMPlexSansArabic-'
                '${style == 'regular' ? 'Regular' : 'Bold'}.ttf',
          );
        }
      });
    }
    // Tests paint shadows solid; the pictures show them as they are.
    debugDisableShadows = _shots.isEmpty;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.binding.defaultBinaryMessenger
      ..setMockStreamHandler(
        const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      )
      ..setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (_) async => ['wifi'],
      )
      ..setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => Directory.systemTemp.path,
      );
    final store = _Store();
    store.values['red_erp_cached_profile'] = jsonEncode({
      'name': 'rep@example.test',
      'user': 'rep@example.test',
      'full_name': 'محمد أحمد',
      'roles': ['WF - Region Manager'],
    });
    AuthService.debugOverrideStore(store);
    AuthService.sessionEpoch++;
    AuthService.debugClearRoles();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    CacheService.useTestDatabase(db);
    addTearDown(db.close);
    final server = _Server(down: down, old: old);
    ErpService.debugOverrideDio(Dio()..httpClientAdapter = server);
    AuthService.debugOverrideDio(Dio()..httpClientAdapter = server);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp.router(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: AppTheme.theme,
          routerConfig: GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => screen),
              GoRoute(
                path: '/:rest(.*)',
                builder: (_, state) => Scaffold(
                  body: Text('at ${Uri.decodeFull(state.uri.path)}'),
                ),
              ),
            ],
          ),
          builder: (_, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    if (_shots.isEmpty) return;
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_shots/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> leave(WidgetTester tester) async {
    debugDisableShadows = true;
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 3);
  }

  final screens = <String, Widget Function()>{
    'invoice': () => const SalesInvoiceScreen(),
    'order': () => const SalesOrderScreen(),
    'payment': () => const PaymentEntryScreen(),
    'expense': () => const ExpensesScreen(),
    'new-customer': () => const CustomerRegistrationScreen(),
    'material': () => const MaterialRequestScreen(),
    'customers': () => const CustomersScreen(),
    'account': () => const AccountScreen(),
    'approvals': () => const PendingApprovalsScreen(),
    'team': () => const TeamDashboardScreen(),
    'visits': () => const CustomerVisitsScreen(),
    'vehicles': () => const VehiclesScreen(),
    'balance': () => const StockBalanceScreen(),
    'movement': () => const StockMovementScreen(),
  };
  for (final MapEntry(key: name, value: screen) in screens.entries) {
    testWidgets('$name fits, also a small phone with large writing', (
      tester,
    ) async {
      await show(tester, screen());
      expect(tester.takeException(), isNull);
      await shoot(tester, name);
      await show(tester, screen(), size: const Size(320, 640), text: 1.5);
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  }

  testWidgets('a movement opens on its details, and from there its document', (
    tester,
  ) async {
    await show(tester, const StockMovementScreen());
    await tester.tap(find.text('خيار هجين 1000 بذرة').first);
    await settle(tester, 4);
    expect(find.text('فتح المستند'), findsOneWidget);
    await shoot(tester, 'movement_open');
    await tester.tap(find.text('فتح المستند'));
    await settle(tester, 6);
    expect(find.textContaining('at /document/Sales Invoice/D-'), findsOne);
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  testWidgets('the car shows its oil and fuel, not the meals', (tester) async {
    await show(tester, const VehiclesScreen());
    await settle(tester);
    expect(find.text('زيت'), findsOneWidget);
    expect(find.text('بنزين'), findsOneWidget);
    expect(find.text('وجبات'), findsNothing);
    expect(find.textContaining('750'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a visit after a sale: its kind chosen, and can be changed', (
    tester,
  ) async {
    await show(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => promptLogVisit(
              context,
              customer: 'C-1',
              referenceDoctype: 'Sales Invoice',
              referenceName: 'INV-1',
              visitType: 'بيع',
            ),
            child: const Text('save'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('save'));
    await settle(tester, 4);
    await tester.tap(find.text('نعم'));
    await settle(tester);
    bool chosen(String type) => tester
        .widget<FilterChip>(find.widgetWithText(FilterChip, type))
        .selected;
    expect(chosen('بيع'), isTrue);
    expect(chosen('متابعة'), isFalse);
    expect(find.textContaining('INV-1'), findsOneWidget);
    await shoot(tester, 'visit_after_sale');
    await tester.tap(find.widgetWithText(FilterChip, 'تحصيل'));
    await settle(tester, 2);
    expect(chosen('بيع'), isTrue);
    expect(chosen('تحصيل'), isTrue);
    await tester.tap(find.widgetWithText(FilterChip, 'بيع'));
    await settle(tester, 2);
    expect(chosen('بيع'), isFalse);
    await leave(tester);
  });

  testWidgets('the way of a document says who has it, and who did what', (
    tester,
  ) async {
    const states = [
      'مسودة',
      'في انتظار مدير المنطقة',
      'في انتظار الحسابات',
      'في انتظار المدير العام',
      'مطلوب تعديل',
      'معتمد نهائيا',
      'مرفوض',
    ];
    final sent = (
      from: 'مسودة',
      to: 'في انتظار مدير المنطقة',
      by: 'أحمد سامي',
      at: DateTime(2026, 12, 30, 9, 10),
    );
    final passed = (
      from: 'في انتظار مدير المنطقة',
      to: 'في انتظار الحسابات',
      by: 'كريم علي',
      at: DateTime(2026, 12, 30, 11, 45),
    );
    for (final (name, holders, moves, said)
        in <(String, List<String>, List<PathMove>, List<String>)>[
          (
            'path_waiting',
            ['محمود حسن'],
            [sent, passed],
            [
              'محمود حسن',
              'بانتظار الموافقة منذ 3 ساعات',
              'المدير العام · الخطوة التالية',
            ],
          ),
          (
            'path_refused',
            [],
            [
              sent,
              passed,
              (
                from: 'في انتظار الحسابات',
                to: 'مرفوض',
                by: 'محمود حسن',
                at: DateTime(2026, 12, 30, 14),
              ),
            ],
            ['رفض المستند · 30/12، 2:00 م'],
          ),
          (
            'path_edit',
            ['أحمد سامي'],
            [
              sent,
              (
                from: 'في انتظار مدير المنطقة',
                to: 'مطلوب تعديل',
                by: 'كريم علي',
                at: DateTime(2026, 12, 30, 12, 30),
              ),
            ],
            [
              'بانتظار تعديل المستند منذ ساعتين',
              // It goes back to whoever had it first.
              'مدير المنطقة · الخطوة التالية',
              'الحسابات · بعد ذلك',
            ],
          ),
          (
            'path_approved',
            [],
            [
              sent,
              passed,
              (
                from: 'في انتظار الحسابات',
                to: 'في انتظار المدير العام',
                by: 'محمود حسن',
                at: DateTime(2026, 12, 30, 13),
              ),
              (
                from: 'في انتظار المدير العام',
                to: 'معتمد نهائيا',
                by: 'سامي فؤاد',
                at: DateTime(2026, 12, 30, 14, 20),
              ),
            ],
            ['سامي فؤاد', 'عرض السجل كاملًا'],
          ),
        ]) {
      await show(
        tester,
        Scaffold(
          backgroundColor: AppColors.lightGray,
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ApprovalPath(
              states: states,
              current: moves.last.to,
              origin: moves.last.from,
              decidedBy: moves.last.by,
              holders: holders,
              moves: moves,
              ahead: const {
                'في انتظار مدير المنطقة': ['كريم علي'],
                'في انتظار الحسابات': ['محمود حسن'],
                'في انتظار المدير العام': ['سامي فؤاد'],
              },
              pictures: {'كريم علي': base64Decode(_face)},
              now: DateTime(2026, 12, 30, 14, 45),
            ),
          ),
        ),
        size: const Size(360, 600),
      );
      await settle(tester, 10);
      for (final text in said) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(tester.takeException(), isNull);
      await shoot(tester, name);
    }
    await leave(tester);
  });

  testWidgets('the stock of a team is told by warehouse, one at a time too', (
    tester,
  ) async {
    _manager = true;
    addTearDown(() => _manager = false);
    await show(tester, const StockBalanceScreen(), size: const Size(360, 800));
    expect(find.text('عدد المخازن: 2'), findsOneWidget);
    expect(find.text('مخزن سيارة - خالد فتحي'), findsOneWidget);
    expect(find.text('طماطم هجين 1000 بذرة'), findsNWidgets(2));
    await shoot(tester, 'balance_team');
    await tester.tap(find.text('خالد فتحي'));
    await settle(tester, 3);
    expect(find.text('طماطم هجين 1000 بذرة'), findsOneWidget);
    expect(find.text('خيار هجين 1000 بذرة'), findsNothing);
    // A search that leaves that warehouse out looks in all of them.
    await tester.enterText(find.byType(TextField), 'خيار');
    await settle(tester, 3);
    expect(find.text('خيار هجين 1000 بذرة'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  testWidgets('late orders: the list by rep, and what to do about one', (
    tester,
  ) async {
    await show(tester, const LateOrdersScreen(), size: const Size(360, 700));
    expect(find.text('متأخرة منذ 9 أيام'), findsOneWidget);
    expect(find.text('متأخرة منذ يوم'), findsOneWidget);
    await shoot(tester, 'late_list');
    await tester.tap(find.text('خالد فتحي (1)'));
    await settle(tester, 3);
    expect(find.text('محل النور'), findsNothing);
    // Two lines: which of them is asked first.
    await tester.tap(find.text('واتساب'));
    await settle(tester, 5);
    expect(find.text('01100000002'), findsOneWidget);
    await shoot(tester, 'late_phone');
    await leave(tester);

    await show(
      tester,
      const DocumentDetailScreen(doctype: 'Sales Order', name: 'SO-1'),
      size: const Size(360, 1100),
    );
    expect(find.text('الطلبية متأخرة منذ 9 أيام'), findsOneWidget);
    expect(find.text('إنشاء فاتورة من الطلبية'), findsOneWidget);
    await shoot(tester, 'late_order');
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  testWidgets('the home card and the badge in the list of orders', (
    tester,
  ) async {
    await show(
      tester,
      Scaffold(
        backgroundColor: AppColors.lightGray,
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: LateOrdersCard(orders: _late),
        ),
      ),
      size: const Size(360, 130),
    );
    expect(find.text('لدى فريقك 3 طلبيات متأخرة'), findsOneWidget);
    await shoot(tester, 'late_card');
    await show(
      tester,
      const Scaffold(body: AllSalesOrdersScreen()),
      size: const Size(360, 480),
    );
    expect(find.byType(LateBadge), findsNWidgets(3));
    await shoot(tester, 'late_orders_tab');
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  testWidgets('the whole page of the visits', (tester) async {
    // The pictures have the real map under the route.
    if (_shots.isNotEmpty) HttpOverrides.global = null;
    await show(
      tester,
      const CustomerVisitsScreen(),
      size: const Size(360, 1400),
    );
    if (_shots.isNotEmpty) await settle(tester, 1200);
    expect(find.text('محل السلام'), findsOneWidget);
    expect(find.byType(VisitMap), findsOneWidget);
    await shoot(tester, 'visits_long');
    await tester.tap(find.text('عملاء متأخرون'));
    await settle(tester);
    expect(find.text('متأخرون (1)'), findsOneWidget);
    await shoot(tester, 'visits_due');
    await leave(tester);
  });

  testWidgets('goods on their way are not in hand', (tester) async {
    await show(tester, const StockBalanceScreen());
    expect(find.text('خيار هجين 1000 بذرة'), findsOneWidget);
    expect(find.text('في الطريق'), findsNothing);
    expect(find.text('عدد الأصناف: 2'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the account shows who is signed in, and the settings', (
    tester,
  ) async {
    await show(tester, const AccountScreen(), size: const Size(360, 1700));
    for (final text in [
      'محمد أحمد',
      'rep@example.test',
      'مدير منطقة',
      'مواعيد الاستحقاق في التقويم',
      'سياسة الخصوصية',
      appVersion,
      'تسجيل الخروج',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    await shoot(tester, 'account_long');
    await tester.tap(find.text('سياسة الخصوصية'));
    await settle(tester, 8);
    expect(find.text('at /privacy-policy'), findsOneWidget);
    await leave(tester);
  });

  test('the version shown is the one built', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: $appVersion+'),
    );
  });

  test('a document waits for whoever can move it on', () {
    expect(statesWaitingFor(_workflow, ['WF - Region Manager']), [
      'في انتظار مدير المنطقة',
    ]);
    expect(statesWaitingFor(_workflow, ['WF - Accounts Manager']), [
      'في انتظار الحسابات',
    ]);
    expect(statesWaitingFor(_workflow, ['WF - Sales Rep']), isEmpty);
    expect(statesWaitingFor(const {}, ['WF - Sales Rep']), isEmpty);
  });

  testWidgets('the approvals open on what waits, one kind to act on', (
    tester,
  ) async {
    await show(tester, const PendingApprovalsScreen());
    expect(find.text('بانتظار موافقتي (2)'), findsOneWidget);
    expect(find.text('محل النور'), findsOneWidget);
    expect(find.text('تاريخ الاستحقاق: 2027-01-30'), findsOneWidget);
    expect(find.text('محل السلام'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    await tester.tap(find.text('فاتورة مبيعات (1)'));
    await settle(tester, 4);
    expect(find.text('محل السلام'), findsNothing);
    expect(find.byType(Checkbox), findsOneWidget);
    await shoot(tester, 'approvals_kind');
    // Opened and only looked at: what was marked stays marked.
    bool marked() => tester.widget<Checkbox>(find.byType(Checkbox)).value!;
    Future<void> openAndBack({required bool approve}) async {
      await tester.tap(find.text('محل النور'));
      await settle(tester, 6);
      expect(find.text('at /document/Sales Invoice/INV-1'), findsOneWidget);
      _invoiceApproved = approve;
      await tester.binding.handlePopRoute();
      await settle(tester, 12);
    }

    addTearDown(() => _invoiceApproved = false);
    await tester.tap(find.byType(Checkbox));
    await settle(tester, 2);
    await openAndBack(approve: false);
    expect(marked(), isTrue);
    await openAndBack(approve: true);
    expect(find.text('محل النور'), findsNothing);
    expect(find.text('بانتظار موافقتي (1)'), findsOneWidget);
    expect(find.text('محل السلام'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a memo names its customer and may pass over the manager', (
    tester,
  ) async {
    await show(tester, const IssuesScreen(), size: const Size(360, 800));
    expect(find.textContaining('محل النور'), findsOneWidget);
    expect(find.textContaining('عالية'), findsOneWidget);
    expect(find.textContaining('CUST-9'), findsNothing);
    await shoot(tester, 'memos');
    await tester.tap(find.text('مذكرة جديدة'));
    await settle(tester, 8);
    expect(find.textContaining('مدير المنطقة ومدير الشركة'), findsOneWidget);
    await shoot(tester, 'memo_new');
    await tester.tap(find.byType(Switch));
    await settle(tester, 3);
    expect(find.textContaining('ولا تظهر لمدير المنطقة'), findsOneWidget);
    await shoot(tester, 'memo_skip');
    expect(tester.takeException(), isNull);
    await leave(tester);

    await show(
      tester,
      const DocumentDetailScreen(doctype: 'Issue', name: 'ISS-1'),
      size: const Size(360, 900),
    );
    for (final text in [
      'محل النور',
      'أحمد سامي',
      'لم تُرسل إليه ولا تظهر له',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('CUST-9'), findsNothing);
    expect(find.text('Open'), findsNothing);
    await shoot(tester, 'memo');
    await leave(tester);
  });

  testWidgets('an expense shows what it was for, and no actions', (
    tester,
  ) async {
    await show(
      tester,
      const DocumentDetailScreen(doctype: 'Expense Claim', name: 'EXP-1'),
      size: const Size(360, 700),
    );
    for (final text in [
      'مدفوع',
      'بنزين',
      'تموين السيارة قبل خط السير',
      'خزينة المندوب',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.textContaining('300'), findsOneWidget);
    for (final text in ['Paid', 'الإجراء التالي', 'أحمد سامي', 'VL-1']) {
      expect(find.text(text), findsNothing, reason: text);
    }
    expect(tester.takeException(), isNull);
    await shoot(tester, 'expense');
    await leave(tester);
  });

  testWidgets('who approves an invoice sees all of it, and its comments', (
    tester,
  ) async {
    await show(
      tester,
      const DocumentDetailScreen(doctype: 'Sales Invoice', name: 'INV-1'),
      size: const Size(360, 1960),
    );
    for (final text in [
      'تاريخ الاستحقاق',
      'فاتورة مبيعات',
      'مواعيد الاستحقاق',
      'إضافة الكل للتقويم',
      '77',
      'تسليم صباحي',
      'مبيد أ',
      'التشغيلة: B-1',
      'مندوب أول',
      'يُرجى مراجعة السعر',
      'مدير الحسابات',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    // The region manager, whose turn it is.
    expect(find.text('تعديل الخصم'), findsOneWidget);
    expect(find.text('كريم علي'), findsOneWidget);
    expect(find.text('بانتظار الموافقة منذ 3 ساعات'), findsOneWidget);
    expect(find.text('محمود حسن'), findsOneWidget);
    expect(find.text('اتصال'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    // Above, and among the dates.
    expect(find.text('2027-01-30'), findsNWidgets(2));
    await shoot(tester, 'invoice_detail');
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  testWidgets('a page has a plain way back and its title in the middle', (
    tester,
  ) async {
    await show(tester, const Scaffold(body: SizedBox()));
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const DueInvoicesScreen()),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final back = find.byType(BackButton);
    expect(back, findsOneWidget);
    expect(
      find.descendant(of: back, matching: find.byType(DecoratedBox)),
      findsNothing,
    );
    expect(tester.getCenter(find.text('فواتير المستحقات')).dx, closeTo(180, 1));
    await shoot(tester, 'bar');
    await leave(tester);
  });

  testWidgets('the due dates offer themselves to the calendar', (tester) async {
    await show(tester, const DueInvoicesScreen());
    expect(find.text('إضافة المواعيد إلى تقويم الهاتف'), findsOneWidget);
    await shoot(tester, 'due');
    await leave(tester);
  });

  testWidgets('approvals that cannot be read are not said to be none', (
    tester,
  ) async {
    await show(tester, const PendingApprovalsScreen(), down: true);
    expect(find.text('لا توجد مستندات بانتظار موافقتك.'), findsNothing);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the manager sees the team, then one rep in detail', (
    tester,
  ) async {
    await show(
      tester,
      const TeamDashboardScreen(),
      size: const Size(360, 1750),
    );
    expect(find.text('95,000 ج.م'), findsOneWidget);
    expect(find.text('يحتاج إلى متابعة'), findsOneWidget);
    expect(find.text('لم يسجّل زيارات منذ 4 أيام'), findsOneWidget);
    expect(find.text('مستحقات متأخرة: 22,000 ج.م'), findsOneWidget);
    await shoot(tester, 'team_summary');
    await tester.tap(find.text('أكبر المديونيات'));
    await settle(tester, 3);
    expect(find.text('متأخر: 8,000 | منذ 45 يوم'), findsOneWidget);
    await tester.tap(find.text('المندوبون'));
    await settle(tester, 6);
    double top(String rep) => tester.getTopLeft(find.text(rep)).dy;
    expect(top('مندوب أول'), lessThan(top('مندوب ثان')));
    // The first has a picture, the other only a letter.
    Finder face(String letter) => find.descendant(
      of: find.byType(RepFace),
      matching: letter.isEmpty ? find.byType(Image) : find.text(letter),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await settle(tester, 3);
    expect(face(''), findsOneWidget);
    expect(face('م'), findsOneWidget);
    await shoot(tester, 'team_reps');
    await tester.tap(find.widgetWithText(ChoiceChip, 'التحصيل'));
    await settle(tester, 3);
    expect(top('مندوب أول'), greaterThan(top('مندوب ثان')));
    await tester.tap(find.text('مندوب أول'));
    await settle(tester, 8);
    expect(find.text('خط السير: خط ١'), findsOneWidget);
    expect(face(''), findsOneWidget);
    expect(find.text('بضاعة السيارة (1 صنف)'), findsOneWidget);
    await shoot(tester, 'team_member');
    await tester.tap(find.text('مستندات بانتظار الاعتماد (1)'));
    await settle(tester, 3);
    await tester.tap(find.text('محل السلام').last);
    await settle(tester, 8);
    expect(find.text('at /document/Sales Invoice/INV-5'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a rep in detail fits a small phone with large writing', (
    tester,
  ) async {
    await show(
      tester,
      TeamMemberScreen(
        rep: Map<String, dynamic>.from((_team['reps'] as List).first as Map),
        month: DateTime(_now.year, _now.month),
        currency: 'ج.م',
        now: _now,
      ),
      size: const Size(320, 3600),
      text: 1.5,
    );
    expect(tester.takeException(), isNull);
    final card = find.ancestor(
      of: find.text('أكبر المديونيات'),
      matching: find.byType(TeamCard),
    );
    double height() => tester.getSize(card).height;
    final closed = height();
    await tester.tap(find.text('أكبر المديونيات'));
    final opening = <double>[];
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      opening.add(height());
    }
    final open = height();
    // It grows little by little, and goes back the same way.
    expect(open, greaterThan(closed));
    expect(
      opening.where((h) => h > closed + 1 && h < open - 1).length,
      greaterThan(3),
    );
    await tester.tap(find.text('أكبر المديونيات'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    expect(height(), inExclusiveRange(closed, open));
    await settle(tester, 3);
    expect(height(), closed);
    await tester.tap(find.text('أكثر العملاء شراءً'));
    await settle(tester, 2);
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  testWidgets('a server without the details still shows the team', (
    tester,
  ) async {
    await show(
      tester,
      const TeamDashboardScreen(),
      old: true,
      size: const Size(360, 1700),
    );
    expect(find.text('95,000 ج.م'), findsOneWidget);
    // Not known is not written as none.
    expect(find.text('مستحقات متأخرة'), findsNothing);
    expect(find.text('الحركة اليومية'), findsNothing);
    await leave(tester);
  });

  testWidgets('a tap on the button asks before it saves', (tester) async {
    var saved = 0;
    await show(
      tester,
      Scaffold(
        body: Center(
          child: SwipeToConfirmButton(
            label: 'اسحب لحفظ الفاتورة',
            onConfirmed: () async {
              saved++;
              return true;
            },
          ),
        ),
      ),
    );
    expect(
      tester.getCenter(find.text('اسحب لحفظ الفاتورة')).dx,
      tester.getCenter(find.byType(SwipeToConfirmButton)).dx,
    );
    await shoot(tester, 'swipe');
    await tester.tap(find.byType(SwipeToConfirmButton));
    await settle(tester, 5);
    expect(find.text('حفظ الفاتورة'), findsOneWidget);
    await shoot(tester, 'tap');
    await tester.tap(find.text('مراجعة البيانات'));
    await settle(tester, 5);
    expect(saved, 0);
    await tester.tap(find.byType(SwipeToConfirmButton));
    await settle(tester, 5);
    await tester.tap(find.text('تأكيد'));
    await settle(tester, 5);
    expect(saved, 1);
    // Saved already: neither asks nor saves again.
    await tester.tap(find.byType(SwipeToConfirmButton));
    await settle(tester, 5);
    expect(find.text('حفظ الفاتورة'), findsNothing);
    expect(saved, 1);
    await leave(tester);
  });

  testWidgets('a swipe is answered with a tick before the page goes on', (
    tester,
  ) async {
    var left = false;
    await show(
      tester,
      Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SwipeGate(
              enabled: true,
              child: SwipeToConfirmButton(
                label: 'اسحب لحفظ الطلبية',
                confirmedLabel: 'تم الحفظ',
                autoResetAfter: const Duration(seconds: 2),
                onConfirmed: () async {
                  await Future<void>.delayed(const Duration(milliseconds: 400));
                  await SwipeToConfirmButton.celebrate();
                  left = true;
                  return true;
                },
              ),
            ),
          ),
        ),
      ),
      size: const Size(360, 130),
    );
    await shoot(tester, 'swipe_1');
    final drag = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.chevron_right_rounded).last),
    );
    await drag.moveBy(const Offset(-30, 0));
    await drag.moveBy(const Offset(-110, 0));
    await tester.pump(const Duration(milliseconds: 200));
    await shoot(tester, 'swipe_2');
    await drag.moveBy(const Offset(-130, 0));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await shoot(tester, 'swipe_3');
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('يُرجى الانتظار'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('تم الحفظ'), findsOneWidget);
    expect(left, isFalse);
    await shoot(tester, 'swipe_4');
    await tester.pump(const Duration(milliseconds: 850));
    expect(left, isTrue);
    await shoot(tester, 'swipe_5');
    // Ready for the next one.
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('تم الحفظ'), findsNothing);
    expect(SwipeToConfirmButton.running.value, isFalse);
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  testWidgets('the save button moves with its own tab', (tester) async {
    for (final page in const [SalesOrderScreen(), SalesInvoiceScreen()]) {
      await show(tester, page);
      final button = find.byType(SwipeToConfirmButton);
      final at = tester.getTopLeft(button).dx;
      final drag = await tester.startGesture(const Offset(180, 300));
      await drag.moveBy(const Offset(40, 0));
      await drag.moveBy(const Offset(190, 0));
      await tester.pump();
      expect(tester.getTopLeft(button).dx, greaterThan(at + 50));
      await drag.up();
      await tester.tap(
        find.textContaining(page is SalesOrderScreen ? 'كل الط' : 'كل الف'),
      );
      await settle(tester);
      expect(button, findsNothing);
      expect(tester.takeException(), isNull);
      await leave(tester);
    }
  });

  testWidgets('what is still to be filled in is named', (tester) async {
    await show(tester, const SalesInvoiceScreen());
    expect(
      find.text('يُرجى استكمال: العميل، الأصناف، رقم الفاتورة الورقية'),
      findsOneWidget,
    );
    await tester.tap(find.text('مرتجع'));
    await settle(tester, 5);
    expect(find.text('اختيار الفاتورة الأصلية'), findsOneWidget);
    expect(find.text('اسحب لحفظ المرتجع'), findsOneWidget);
    await shoot(tester, 'return');
    await leave(tester);
  });

  testWidgets('a receipt says where the money goes', (tester) async {
    await show(
      tester,
      const PaymentEntryScreen(
        presetCustomer: PickedRecord(name: 'C-1', label: 'محل السلام'),
      ),
      size: const Size(360, 1100),
    );
    expect(find.text('3,500.00 ج.م'), findsOneWidget);
    expect(
      find.text('يُرجى استكمال: المبلغ، رقم الإيصال الورقي، الخزنة'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextFormField).first, '4000');
    await settle(tester, 3);
    expect(find.text('يُخصم من الفواتير المستحقة'), findsOneWidget);
    expect(find.text('3,500.00'), findsOneWidget);
    expect(find.text('500.00'), findsOneWidget);
    // The invoices are there for whoever wants to change that.
    expect(find.text('INV-7'), findsNothing);
    await shoot(tester, 'payment_filled');
    await tester.ensureVisible(find.text('تغيير طريقة التوزيع'));
    await tester.tap(find.text('تغيير طريقة التوزيع'));
    await settle(tester, 3);
    await tester.ensureVisible(find.text('INV-7'));
    await tester.tap(find.text('INV-7'));
    await settle(tester, 3);
    expect(find.text('يُخصم من أقدم المستحقات الأخرى'), findsOneWidget);
    await tester.ensureVisible(find.byType(CheckboxListTile).first);
    await tester.tap(find.byType(CheckboxListTile).first);
    await settle(tester, 3);
    expect(find.text('4,000.00'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('an expense asks for the kind, then for the rest', (
    tester,
  ) async {
    await show(tester, const ExpensesScreen());
    await tester.tap(find.text('مصروف سيارة'));
    await settle(tester, 5);
    await shoot(tester, 'expense_kind');
    await tester.tap(find.text('وقود'));
    await settle(tester, 5);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('كمية الوقود'), findsWidgets);
    await shoot(tester, 'expense_fuel');
    await leave(tester);
  });

  testWidgets('a line of an invoice', (tester) async {
    var quantity = 2.0;
    await show(
      tester,
      Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) => ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const FormStep(2, 'الأصناف', done: true),
              ItemLineCard(
                name: 'شطة جولد 250 جم',
                quantity: quantity,
                price: 1250.5,
                maximum: 3,
                onQuantity: (q) => setState(() => quantity = q),
                onRemove: () {},
              ),
              const TotalCard(label: 'الإجمالي', value: '2,501.00 ج.م'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('2,501.00 ج.م'), findsNWidgets(2));
    await shoot(tester, 'line');
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('زيادة الكمية'), warnIfMissed: false);
      await settle(tester, 2);
      // No more than there is.
      expect(quantity, 3);
    }
    await leave(tester);
  });

  group('the rating', () {
    late DateTime now;
    setUp(() {
      now = DateTime(2027, 1, 1, 9);
      RatingRequest.store = _Store();
      RatingRequest.onAndroid = true;
      RatingRequest.now = () => now;
    });
    tearDown(() {
      RatingRequest.onAndroid = false;
      RatingRequest.now = DateTime.now;
    });
    Future<void> tenDays() async {
      for (var i = 0; i < 9; i++) {
        expect(await RatingRequest.isDue(), isFalse);
        expect(await RatingRequest.isDue(), isFalse);
        now = now.add(const Duration(days: 1));
      }
    }

    test('after ten days of use, and two weeks after "later"', () async {
      await tenDays();
      expect(await RatingRequest.isDue(), isTrue);
      await RatingRequest.later();
      now = now.add(const Duration(days: 13));
      expect(await RatingRequest.isDue(), isFalse);
      now = now.add(const Duration(days: 1));
      expect(await RatingRequest.isDue(), isTrue);
      await RatingRequest.done();
      now = now.add(const Duration(days: 400));
      expect(await RatingRequest.isDue(), isFalse);
    });

    for (final (choice, stores, again) in const [
      ('التقييم على Google Play', 1, false),
      ('التذكير لاحقًا', 0, true),
      ('عدم الإظهار مجددًا', 0, false),
    ]) {
      testWidgets('card: $choice', (tester) async {
        await tester.runAsync(tenDays);
        final play = _Play();
        await show(
          tester,
          Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: RatingCard(updates: play),
              ),
            ),
          ),
        );
        await settle(tester, 30);
        await shoot(tester, 'rating');
        await tester.tap(find.text(choice));
        await settle(tester, 8);
        expect(find.text('هل ترغب في تقييم التطبيق؟'), findsNothing);
        expect(play.stores, stores);
        now = now.add(const Duration(days: 15));
        expect(await tester.runAsync(RatingRequest.isDue), again);
        await leave(tester);
      });
    }
  });
}
