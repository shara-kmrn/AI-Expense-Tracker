import 'dart:convert';

import 'package:expense_tracker/app/app.dart';
import 'package:expense_tracker/core/storage/session_store.dart';
import 'package:expense_tracker/features/auth/data/auth_repository.dart';
import 'package:expense_tracker/features/auth/presentation/auth_controller.dart';
import 'package:expense_tracker/features/budgets/data/budget_repository.dart';
import 'package:expense_tracker/features/savings/data/savings_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;

import 'auth_test.dart' show profile, tokens;
import 'incomes_test.dart' show api, history, income, json, tap;
import 'transfers_test.dart' show wallet;

const identifier = '10000000-0000-4000-8000-000000000031';

Map<String, Object?> budget(String month) => {
  'id': identifier,
  'category': null,
  'month': month,
  'amount': '7.01',
  'spent': '10.02',
  'remaining': '0.00',
  'overspent': '3.01',
  'warning_threshold': 80,
  'version': 1,
  'status': 'EXCEEDED',
  'archived_at': null,
};

Future<GoRouter> boot(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) dispatch,
) async {
  final apiClient = api((request) {
    final path = request.url.path;
    if (path.endsWith('/login')) return tokens();
    if (path.endsWith('/me')) return profile();
    return dispatch(request);
  });
  final auth = AuthController(AuthRepository(apiClient), MemorySessionStore());
  await tester.pumpWidget(ExpenseTrackerApp(auth: auth));
  await tester.pumpAndSettle();
  final router = GoRouter.of(tester.element(find.text('Welcome back')));
  await auth.login('test@example.com', 'fixture');
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('bill-payment expense hides edit and delete actions', (
    tester,
  ) async {
    final router = await boot(tester, (request) async {
      if (request.url.path.endsWith('/expenses/$identifier')) {
        return json({
          ...income(title: 'Paid utility'),
          'id': identifier,
          'expense_date': '2024-02-29',
          'bill_payment_protected': true,
        });
      }
      return history([]);
    });
    router.go('/home/expenses/$identifier');
    await tester.pumpAndSettle();
    expect(find.text('Paid utility'), findsOneWidget);
    expect(find.text('Bill-payment expenses are read-only.'), findsOneWidget);
    expect(find.text('Edit expense'), findsNothing);
    expect(find.text('Delete expense'), findsNothing);
  });

  test('budget and savings aggregate models retain exact minor units', () {
    final parsed = Budget.fromJson({
      ...budget('2024-02'),
      'spent': '19999999999999999.99',
    });
    expect(parsed.spent, BigInt.parse('1999999999999999999'));
    expect(parsed.overspent, BigInt.from(301));
    final saved = SavingsSummary.fromJson({
      'total_reserved': '10000000000000000.01',
      'total_wallet_balance': '10000000000000000.03',
      'total_available': '0.02',
    });
    expect(saved.total - saved.reserved, saved.available);
  });

  testWidgets(
    'budget creation refreshes utilization and can select a prior month at 360 by 640',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      String? currentMonth;
      String? postedMonth;
      final router = await boot(tester, (request) async {
        if (request.url.path.endsWith('/budgets')) {
          if (request.method == 'POST') {
            final body = jsonDecode(request.body) as Map;
            expect(body['scope'], 'OVERALL');
            expect(body['amount'], '7.01');
            postedMonth = body['month'] as String;
            return json(budget(postedMonth!), 201);
          }
          currentMonth = request.url.queryParameters['month'];
          return history(
            postedMonth != null && currentMonth == postedMonth
                ? [budget(postedMonth!)]
                : [],
          );
        }
        return history([]);
      });
      router.go('/home/budgets');
      await tester.pumpAndSettle();
      await tap(tester, find.text('New budget'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Limit (LKR)'),
        '7.01',
      );
      await tap(tester, find.text('Save budget'));
      expect(postedMonth, currentMonth);
      expect(find.textContaining('Exceeded'), findsOneWidget);
      expect(find.text('LKR 3.01'), findsOneWidget);
      await tap(tester, find.byTooltip('Previous month'));
      expect(currentMonth, isNot(postedMonth));
      expect(find.text('No budgets in this view.'), findsOneWidget);
    },
  );

  testWidgets(
    'recurring uncertain execution preserves its key and date after leaving details',
    (tester) async {
      var executed = false;
      final keys = <String?>[];
      final schedule = {
        'id': identifier,
        'kind': 'EXPENSE',
        'title': 'Membership',
        'amount': '1.02',
        'wallet_id': identifier,
        'category_id': identifier,
        'frequency': 'MONTHLY',
        'start_date': '2024-02-29',
        'status': 'ACTIVE',
        'next_date': '2024-02-29',
        'version': 1,
      };
      final router = await boot(tester, (request) async {
        final path = request.url.path;
        if (path.endsWith('/recurring-transactions')) {
          return history([schedule]);
        }
        if (path.endsWith('/occurrences')) {
          return history(
            executed
                ? [
                    {'occurrence_date': '2024-02-29', 'expense_id': identifier},
                  ]
                : [],
          );
        }
        if (path.endsWith('/execute')) {
          keys.add(request.headers['idempotency-key']);
          expect(jsonDecode(request.body), {'occurrence_date': '2024-02-29'});
          if (keys.length == 1) {
            throw http.ClientException('Synthetic uncertain execution');
          }
          executed = true;
          return json({'id': identifier}, 201);
        }
        if (path.endsWith(identifier)) return json(schedule);
        return history([]);
      });
      router.go('/home/recurring');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Membership'));
      await tap(tester, find.text('Process due'));
      await tap(tester, find.text('Confirm'));
      expect(keys, hasLength(1));
      expect(find.text('Retry same operation'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.text('Membership'));
      await tap(tester, find.text('Retry same operation'));
      expect(keys, [keys.first, keys.first]);
      expect(keys.first, isNotNull);
      expect(find.text('View financial record'), findsOneWidget);
    },
  );

  testWidgets(
    'bill payment displays available funds and retries the same confirmed payment',
    (tester) async {
      var paid = false;
      final keys = <String?>[];
      final bodies = <String>[];
      final router = await boot(tester, (request) async {
        final path = request.url.path;
        if (path.endsWith('/wallets')) {
          return history([
            {
              ...wallet(identifier, 'Cash wallet', 'CASH', '7.01'),
              'reserved_balance': '2.00',
            },
          ]);
        }
        if (path.endsWith('/payments')) {
          return history(
            paid
                ? [
                    {
                      'expense_id': identifier,
                      'payment_date': '2024-02-29',
                      'amount': '5.01',
                    },
                  ]
                : [],
          );
        }
        if (path.endsWith('/pay')) {
          keys.add(request.headers['idempotency-key']);
          bodies.add(request.body);
          if (keys.length == 1) {
            throw http.ClientException('Synthetic uncertain payment');
          }
          paid = true;
          return json({'expense_id': identifier}, 201);
        }
        if (path.endsWith('/bills/$identifier')) {
          return json({
            'id': identifier,
            'title': 'Power bill',
            'amount': '5.01',
            'due_date': '2024-02-29',
            'due_status': paid ? 'PAID' : 'OVERDUE',
            'category_id': identifier,
            'preferred_wallet_id': identifier,
            'version': paid ? 2 : 1,
          });
        }
        return history([]);
      });
      router.go('/home/bills/$identifier');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Record payment'));
      expect(find.text('Available to spend'), findsOneWidget);
      await tap(tester, find.text('Back'));
      expect(keys, isEmpty);
      await tap(tester, find.text('Record payment'));
      await tap(tester, find.text('Confirm payment'));
      expect(keys, hasLength(1));
      await tap(tester, find.text('Retry same payment'));
      expect(keys, [keys.first, keys.first]);
      expect(keys.first, isNotNull);
      expect(bodies.last, bodies.first);
      expect(find.textContaining('View expense'), findsOneWidget);
    },
  );
}
