import 'dart:async';
import 'dart:convert';

import 'package:expense_tracker/app/app.dart';
import 'package:expense_tracker/core/storage/session_store.dart';
import 'package:expense_tracker/features/auth/data/auth_repository.dart';
import 'package:expense_tracker/features/auth/presentation/auth_controller.dart';
import 'package:expense_tracker/features/dashboard/data/dashboard_repository.dart';
import 'package:expense_tracker/features/dashboard/presentation/dashboard_controller.dart';
import 'package:expense_tracker/features/dashboard/presentation/expense_category_chart.dart';
import 'package:expense_tracker/features/incomes/data/income_repository.dart'
    show colomboToday;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;

import 'auth_test.dart' show profile, tokens;
import 'incomes_test.dart' show api, json, tap;
import 'transfers_test.dart'
    show firstWallet, history, originalId, reversalId, transfer, wallet;

Map<String, dynamic> overview(
  String? month, {
  String total = '12345678901234567.89',
}) => {
  'currency': 'LKR',
  'month': month,
  'current_total_balance': total,
  'monthly_income': '1.01',
  'monthly_expenses': '2.02',
  'net_cash_flow': '-1.01',
  'active_wallet_count': 1,
  'wallet_breakdown': [
    {'type': 'CASH', 'balance': total},
  ],
  'wallets': [
    {'id': firstWallet, 'name': 'Cash box', 'type': 'CASH', 'balance': total},
  ],
  'recent_transactions': [activityEntry()],
};

Map<String, dynamic> activityEntry({bool reversed = false}) => {
  'id': reversed ? reversalId : originalId,
  'type': reversed ? 'TRANSFER_REVERSAL' : 'TRANSFER',
  'title': reversed ? 'Transfer reversal' : 'Wallet transfer',
  'amount': '2.02',
  'currency': 'LKR',
  'transaction_date': '2024-02-29',
  'source_wallet': {'name': 'Cash box'},
  'destination_wallet': {'name': 'Bank account'},
  'status': reversed ? 'reversal' : 'reversed',
};

http.Response chart(String? month) => json({
  'currency': 'LKR',
  'months': [
    {
      'month': month,
      'income': '1.01',
      'expenses': '2.02',
      'net_cash_flow': '-1.01',
    },
  ],
});

http.Response spending() => json({
  'currency': 'LKR',
  'total_expenses': '2.02',
  'categories': [
    {'name': 'Groceries', 'amount': '2.02', 'count': 2, 'is_active': false},
  ],
});

void main() {
  testWidgets(
    'category chart preserves totals when grouping and expanding Other',
    (tester) async {
      final data = ExpenseBreakdown.fromJson({
        'currency': 'LKR',
        'total_expenses': '8.03',
        'categories': [
          for (var i = 0; i < 7; i++)
            {
              'name': 'Category $i',
              'amount': i < 5 ? '1.00' : (i == 5 ? '2.01' : '1.02'),
              'count': 1,
              'is_active': true,
            },
        ],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ExpenseCategoryChart(data)),
          ),
        ),
      );
      expect(find.text('LKR 8.03'), findsOneWidget);
      expect(find.text('Other categories'), findsOneWidget);
      expect(find.text('LKR 3.03'), findsOneWidget);
      expect(find.text('Category 5'), findsNothing);
      await tap(tester, find.text('See all remaining categories'));
      expect(find.text('Category 5'), findsOneWidget);
      expect(find.text('LKR 2.01'), findsOneWidget);
      expect(find.text('LKR 1.02'), findsOneWidget);
    },
  );

  test(
    'new period and account changes invalidate pending dashboard responses',
    () async {
      final oldMonth = Completer<http.Response>();
      final oldOwner = Completer<http.Response>();
      final requests = <http.Request>[];
      var owner = 'owner-one';
      var failTrend = false;
      final client = api((request) {
        final path = request.url.path;
        final month = request.url.queryParameters['month'];
        if (path.endsWith('/login')) return tokens();
        if (path.endsWith('/logout')) return http.Response('', 204);
        if (path.endsWith('/me')) {
          final data = jsonDecode(profile().body) as Map<String, dynamic>;
          return json({...data, 'id': owner});
        }
        if (path.endsWith('/overview')) {
          requests.add(request);
          if (requests.length == 1) return oldMonth.future;
          if (requests.length == 3) return oldOwner.future;
          return json(
            overview(
              month,
              total: owner == 'owner-one' ? '12345678901234567.89' : '0.00',
            ),
          );
        }
        if (path.endsWith('/cash-flow')) {
          return failTrend ? json({}, 503) : chart(month);
        }
        return spending();
      });
      final auth = AuthController(AuthRepository(client), MemorySessionStore());
      addTearDown(auth.dispose);
      await auth.login('first@example.com', 'fixture');
      final controller = DashboardController(auth, DashboardRepository(client));
      addTearDown(controller.dispose);

      final first = controller.reload();
      expect(identical(controller.reload(), first), isTrue);
      await controller.select('2024-02');
      expect(
        controller.overview.data!.balance,
        BigInt.parse('1234567890123456789'),
      );
      expect(controller.overview.data!.net, BigInt.from(-101));
      oldMonth.complete(json(overview('2024-01', total: '1.00')));
      await first;
      expect(controller.overview.data!.month, '2024-02');
      final pending = controller.reload();
      await auth.logout();
      owner = 'owner-two';
      await auth.login('second@example.com', 'fixture');
      expect(controller.overview.data, isNull);
      oldOwner.complete(json(overview('2024-02')));
      await pending;
      expect(controller.overview.data, isNull);
      await controller.reload();
      expect(controller.overview.data!.balance, BigInt.zero);
      failTrend = true;
      await controller.reload();
      expect(controller.overview.error, isNull);
      expect(controller.overview.data!.balance, BigInt.zero);
      expect(controller.cashFlow.error, isNotNull);
      expect(controller.cashFlow.data, isNotEmpty);
      expect(requests.first.headers['authorization'], isNotEmpty);
    },
  );

  testWidgets(
    'dashboard separates period totals from current balances and marks failed refresh',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.35;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var failOverview = false;
      final months = <String>[];
      final client = api((request) {
        final path = request.url.path;
        final month = request.url.queryParameters['month'];
        if (path.endsWith('/login')) return tokens();
        if (path.endsWith('/me')) return profile();
        if (path.endsWith('/overview')) {
          months.add(month!);
          return failOverview ? json({}, 503) : json(overview(month));
        }
        if (path.endsWith('/cash-flow')) return chart(month);
        if (path.endsWith('/expense-breakdown')) return spending();
        if (path.endsWith('/wallets')) {
          return history([wallet(firstWallet, 'Cash box', 'CASH', '5.00')]);
        }
        if (path.endsWith('/summary')) {
          return json({
            'currency': 'LKR',
            'total_active_balance': '5.00',
            'active_count': 1,
            'archived_count': 0,
            'balances_by_type': {
              'CASH': '5.00',
              'BANK': '0.00',
              'DIGITAL': '0.00',
            },
          });
        }
        return history([]);
      });
      final auth = AuthController(AuthRepository(client), MemorySessionStore());
      await tester.pumpWidget(ExpenseTrackerApp(auth: auth));
      await tester.pumpAndSettle();
      await auth.login('test@example.com', 'fixture');
      await tester.pumpAndSettle();
      expect(find.text('Welcome, Test User'), findsOneWidget);
      expect(find.text('LKR 12,345,678,901,234,567.89'), findsOneWidget);
      expect(find.text('−LKR 1.01'), findsOneWidget);
      final picker = find.widgetWithIcon(
        TextButton,
        Icons.calendar_month_outlined,
      );
      await tap(tester, picker);
      final dialog = find.byType(AlertDialog);
      await tap(tester, find.byTooltip('Previous year'));
      final localizations = MaterialLocalizations.of(tester.element(dialog));
      final prior = DateTime(colomboToday().year - 1, 1);
      await tap(tester, find.text(localizations.formatMonthYear(prior)));
      expect(months.last, '${prior.year}-01');
      expect(find.text('LKR 12,345,678,901,234,567.89'), findsOneWidget);

      failOverview = true;
      final refresh = tester.state<RefreshIndicatorState>(
        find.byType(RefreshIndicator),
      );
      unawaited(refresh.show());
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Refresh failed. Showing previous data.'),
        findsWidgets,
      );
      expect(find.text('LKR 12,345,678,901,234,567.89'), findsOneWidget);
      expect(tester.takeException(), isNull);
      failOverview = false;
      await tap(tester, find.text('Wallets'));
      expect(find.text('My wallets'), findsOneWidget);
      final priorRequests = months.length;
      await tap(tester, find.text('Home'));
      expect(months.length, greaterThan(priorRequests));
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
    },
  );

  testWidgets('dashboard reads the new balance after creating a wallet', (
    tester,
  ) async {
    var created = false;
    var overviewReads = 0;
    final client = api((request) {
      final path = request.url.path;
      final month = request.url.queryParameters['month'];
      if (path.endsWith('/login')) return tokens();
      if (path.endsWith('/me')) return profile();
      if (path.endsWith('/overview')) {
        overviewReads++;
        final data = overview(month, total: created ? '12.34' : '0.00');
        if (!created) {
          data['active_wallet_count'] = 0;
          data['wallets'] = [];
          data['wallet_breakdown'] = [];
        }
        return json(data);
      }
      if (path.endsWith('/cash-flow')) return chart(month);
      if (path.endsWith('/expense-breakdown')) return spending();
      if (path.endsWith('/wallets') && request.method == 'POST') {
        created = true;
        return json(wallet(firstWallet, 'New cash', 'CASH', '12.34'), 201);
      }
      return history([]);
    });
    final auth = AuthController(AuthRepository(client), MemorySessionStore());
    await tester.pumpWidget(ExpenseTrackerApp(auth: auth));
    await tester.pumpAndSettle();
    await auth.login('test@example.com', 'fixture');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Create wallet'), 180);
    await tap(tester, find.text('Create wallet'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Wallet name'),
      'New cash',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Opening balance'),
      '12.34',
    );
    final readsBeforeSave = overviewReads;
    await tap(tester, find.text('Create wallet'));
    expect(created, isTrue);
    expect(overviewReads, greaterThan(readsBeforeSave));
    await tester.scrollUntilVisible(find.text('Current wallet balance'), -180);
    expect(find.text('Current wallet balance'), findsOneWidget);
    expect(find.text('LKR 12.34'), findsWidgets);
  });

  testWidgets(
    'guarded Activity supports paging, combined filters and transfer details',
    (tester) async {
      final queries = <Map<String, String>>[];
      final client = api((request) {
        final path = request.url.path;
        if (path.endsWith('/login')) return tokens();
        if (path.endsWith('/me')) return profile();
        if (path.endsWith('/overview')) {
          return json(overview(request.url.queryParameters['month']));
        }
        if (path.endsWith('/cash-flow')) {
          return chart(request.url.queryParameters['month']);
        }
        if (path.endsWith('/expense-breakdown')) return spending();
        if (path.endsWith('/wallets')) {
          return history(
            request.url.queryParameters['active'] == 'false'
                ? []
                : [wallet(firstWallet, 'Cash box', 'CASH', '5.00')],
          );
        }
        if (path.endsWith('/transactions')) {
          final query = request.url.queryParameters;
          queries.add(query);
          if (query.containsKey('q')) return history([]);
          if (query['offset'] == '30') {
            return history([activityEntry(reversed: true)]);
          }
          return history([
            activityEntry(),
          ], next: query.containsKey('type') ? null : 30);
        }
        if (path.endsWith(originalId)) return json(transfer(reversed: true));
        return history([]);
      });
      final auth = AuthController(AuthRepository(client), MemorySessionStore());
      await tester.pumpWidget(ExpenseTrackerApp(auth: auth));
      await tester.pumpAndSettle();
      GoRouter.of(tester.element(find.text('Welcome back')))
          .go('/home/activity');
      await tester.pumpAndSettle();
      expect(find.text('Welcome back'), findsOneWidget);
      expect(queries, isEmpty);
      await auth.login('test@example.com', 'fixture');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Activity'));
      await tap(tester, find.text('Load more'));
      expect(queries.last['offset'], '30');
      expect(find.text('Transfer reversal'), findsOneWidget);
      await tap(tester, find.text('Wallet transfer'));
      expect(find.text('Transfer details'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(queries.last['offset'], '0');

      await tap(
        tester,
        find.widgetWithText(
          DropdownButtonFormField<ActivityKind>,
          'Transaction type',
        ),
      );
      await tap(tester, find.text('Transfer').last);
      await tap(
        tester,
        find.widgetWithText(DropdownButtonFormField<String>, 'Wallet'),
      );
      await tap(tester, find.text('Cash box').last);
      final search = find.widgetWithText(TextField, 'Search transactions');
      await tester.enterText(search, 'ATM 100%');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(queries.last, containsPair('type', 'TRANSFER'));
      expect(queries.last, containsPair('wallet_id', firstWallet));
      expect(queries.last, containsPair('q', 'ATM 100%'));
      expect(find.text('No transactions match.'), findsOneWidget);
    },
  );
}
