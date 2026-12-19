import 'dart:async';
import 'dart:convert';

import 'package:expense_tracker/app/app.dart';
import 'package:expense_tracker/app/theme.dart';
import 'package:expense_tracker/core/network/api_client.dart';
import 'package:expense_tracker/core/storage/session_store.dart';
import 'package:expense_tracker/features/analytics/analytics_page.dart';
import 'package:expense_tracker/features/auth/presentation/auth_controller.dart';
import 'package:expense_tracker/features/notifications/notifications_page.dart';
import 'package:expense_tracker/features/reports/reports_page.dart';
import 'package:expense_tracker/features/settings/settings_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'auth_test.dart' show profile, repo, tokens;
import 'incomes_test.dart' show json, tap;

Map<String, dynamic> settings(String theme, int version) => {
  'theme_mode': theme,
  'version': version,
  'bill_reminder_days': 3,
  for (final key in UserPreferences.notificationLabels.keys) key: true,
};

Future<void> settingsIdle(SettingsController controller) async {
  if (!controller.busy) return;
  final settled = Completer<void>();
  void check() {
    if (!controller.busy && !settled.isCompleted) settled.complete();
  }

  controller.addListener(check);
  try {
    await settled.future.timeout(const Duration(seconds: 2));
  } finally {
    controller.removeListener(check);
  }
}

void main() {
  testWidgets('system theme follows platform brightness on a compact screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final auth = AuthController(
      repo(
        (request) => switch (request.url.path.split('/').last) {
          'login' => tokens(),
          'me' => profile(),
          'settings' => json(settings('SYSTEM', 1)),
          _ => json({}, 503),
        },
      ),
      MemorySessionStore(),
    );
    addTearDown(auth.dispose);
    await tester.pumpWidget(ExpenseTrackerApp(auth: auth));
    await tester.pumpAndSettle();
    await auth.login('fixture@example.com', 'fixture');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Settings'));
    Brightness brightness() =>
        Theme.of(tester.element(find.text('Appearance'))).brightness;
    expect(brightness(), Brightness.light);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('a binary response from a previous session is discarded', () async {
    final started = Completer<void>();
    final previousReport = Completer<http.Response>();
    var owner = 'account-one';
    final auth = AuthController(
      repo((request) {
        final path = request.url.path;
        if (path.endsWith('/login')) return tokens(owner);
        if (path.endsWith('/me')) {
          final data = jsonDecode(profile().body) as Map<String, dynamic>;
          return json({...data, 'id': owner});
        }
        if (path.endsWith('/logout')) return http.Response('', 204);
        started.complete();
        return previousReport.future;
      }),
      MemorySessionStore(),
    );
    addTearDown(auth.dispose);
    await auth.login('fixture-one@example.com', 'fixture');
    final result = auth.authenticatedRead(
      (token) => auth.repository.client.download(
        Endpoint.reportPdf,
        bearer: token,
        query: const {},
      ),
    );
    final rejected = expectLater(result, throwsA(isA<ApiFailure>()));
    await started.future;
    await auth.logout();
    owner = 'account-two';
    await auth.login('fixture-two@example.com', 'fixture');
    previousReport.complete(
      http.Response(
        '%PDF-fixture',
        200,
        headers: {'content-type': 'application/pdf'},
      ),
    );
    await rejected;
    expect(auth.user?.id, 'account-two');
  });

  test('settings persist, reload on conflict, and clear at logout', () async {
    var stored = settings('DARK', 1);
    final auth = AuthController(
      repo((request) {
        final endpoint = request.url.path.split('/').last;
        if (endpoint == 'login') return tokens();
        if (endpoint == 'me') return profile();
        if (endpoint == 'logout') return http.Response('', 204);
        if (request.method == 'PATCH') {
          final input = jsonDecode(request.body) as Map<String, dynamic>;
          if (input.remove('expected_version') != stored['version']) {
            return json({}, 409);
          }
          stored = {
            ...stored,
            ...input,
            'version': (stored['version'] as int) + 1,
          };
        }
        return json(stored);
      }),
      MemorySessionStore(),
    );
    addTearDown(auth.dispose);
    await auth.login('fixture@example.com', 'fixture');
    final controller = SettingsController(auth);
    addTearDown(controller.dispose);
    await settingsIdle(controller);
    expect(controller.preferences?.theme, ThemeMode.dark);
    await controller.save('theme_mode', 'SYSTEM');
    expect(controller.preferences?.theme, ThemeMode.system);
    await controller.save('budget_warning', false);
    expect(controller.preferences?.alerts['budget_warning'], isFalse);
    stored = settings('LIGHT', 4);
    await controller.save('theme_mode', 'DARK');
    expect(controller.preferences?.theme, ThemeMode.light);
    expect(controller.message, contains('Could not confirm'));
    await auth.logout();
    expect(controller.preferences, isNull);
  });

  test(
    'binary export uses bearer, rejects redirects and validates MIME',
    () async {
      var response = http.Response(
        '%PDF-example',
        200,
        headers: {'content-type': 'application/pdf'},
      );
      final authRepo = repo((request) {
        expect(request.method, 'GET');
        expect(request.followRedirects, isFalse);
        expect(request.headers['authorization'], 'Bearer synthetic');
        expect(request.headers['accept'], 'application/pdf');
        expect(request.url.queryParameters['start_date'], '2024-02-01');
        return response;
      });
      Future<void> download() => authRepo.client.download(
        Endpoint.reportPdf,
        bearer: 'synthetic',
        query: {'start_date': '2024-02-01'},
      );
      await download();
      response = http.Response(
        '',
        302,
        headers: {'location': 'https://example.com/'},
      );
      await expectLater(download(), throwsA(isA<ApiFailure>()));
      response = http.Response(
        '{}',
        200,
        headers: {'content-type': 'application/json'},
      );
      await expectLater(download(), throwsA(isA<ApiFailure>()));
      response = http.Response(
        'x' * (8 * 1024 * 1024 + 1),
        200,
        headers: {'content-type': 'application/pdf'},
      );
      await expectLater(download(), throwsA(isA<ApiFailure>()));
    },
  );

  testWidgets('notification statuses can be marked individually and in bulk', (
    tester,
  ) async {
    const id = '10000000-0000-4000-8000-000000000001';
    var unread = true;
    var all = 0;
    final auth = AuthController(
      repo((request) {
        final path = request.url.path;
        if (path.endsWith('/login')) return tokens();
        if (path.endsWith('/me')) return profile();
        if (path.endsWith('/sync')) {
          return json({'created_count': 0, 'next_offset': null});
        }
        if (path.endsWith('/unread-count')) {
          return json({'unread_count': all > 0 ? 0 : (unread ? 2 : 1)});
        }
        if (path.endsWith('/read-all')) {
          all++;
          return json({'updated_count': 1});
        }
        if (path.endsWith('/$id/read')) {
          unread = false;
          return json({});
        }
        return json({
          'items': [
            {
              'id': id,
              'title': 'Bill due today',
              'entity_type': 'BILL',
              'entity_id': id,
              'severity': 'WARNING',
              'event_date': '2024-02-01',
              'read_at': unread ? null : '2024-02-01T12:00:00Z',
            },
          ],
          'next_offset': null,
        });
      }),
      MemorySessionStore(),
    );
    addTearDown(auth.dispose);
    await auth.login('fixture@example.com', 'fixture');
    await tester.pumpWidget(
      MaterialApp(theme: lightTheme(), home: NotificationsPage(auth)),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 unread'), findsOneWidget);
    await tap(tester, find.byTooltip('Mark as read'));
    expect(find.text('1 unread'), findsOneWidget);
    await tap(tester, find.text('Mark all as read'));
    expect(find.text('0 unread'), findsOneWidget);
    expect(
      FinancialAlert.fromJson({
        'id': id,
        'title': 'Bill',
        'severity': 'INFO',
        'event_date': '2024-02-01',
        'entity_type': 'BILL',
        'entity_id': id,
      }).destination,
      '/home/bills/$id',
    );
  });

  testWidgets(
    'reports use the native file picker only after confirm and retry',
    (tester) async {
      var downloads = 0;
      final methods = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(reportFiles, (call) async {
        methods.add(call.method);
        if (call.method == 'choose') return 'fixture-selection';
        expect(call.arguments['selection'], 'fixture-selection');
        expect(call.arguments['bytes'], isNotEmpty);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(reportFiles, null));
      final auth = AuthController(
        repo((request) {
          final path = request.url.path;
          if (path.endsWith('/login')) return tokens();
          if (path.endsWith('/me')) return profile();
          if (path.endsWith('/pdf')) {
            downloads++;
            if (downloads == 1) return json({}, 422);
            return http.Response(
              '%PDF-fixture',
              200,
              headers: {'content-type': 'application/pdf'},
            );
          }
          return json({'items': [], 'next_offset': null});
        }),
        MemorySessionStore(),
      );
      addTearDown(auth.dispose);
      await auth.login('fixture@example.com', 'fixture');
      await tester.pumpWidget(MaterialApp(home: ReportsPage(auth)));
      await tester.pumpAndSettle();
      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.scrollUntilVisible(
          find.text('Generate and save report'),
          200,
        );
        await tester.tap(find.text('Generate and save report'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tap(tester, find.text('Continue'));
        expect(downloads, attempt + 1);
        if (attempt == 0) expect(methods, isEmpty);
      }
      expect(methods, ['choose', 'write']);
      expect(find.text('Report saved.'), findsOneWidget);
    },
  );

  testWidgets(
    'latest analytics period wins and preserves large negative amounts',
    (tester) async {
      final first = Completer<http.Response>();
      final latest = Completer<http.Response>();
      final auth = AuthController(
        repo((request) {
          final path = request.url.path;
          if (path.endsWith('/login')) return tokens();
          if (path.endsWith('/me')) return profile();
          if (path.endsWith('/analytics/overview')) {
            return request.url.queryParameters['period'] == 'month'
                ? first.future
                : latest.future;
          }
          return json({'items': [], 'next_offset': null});
        }),
        MemorySessionStore(),
      );
      addTearDown(auth.dispose);
      await auth.login('fixture@example.com', 'fixture');
      await tester.pumpWidget(
        MaterialApp(theme: lightTheme(), home: AnalyticsPage(auth)),
      );
      await tester.pump();
      await tester.tap(find.text('Weekly'));
      await tester.pump();
      Map<String, dynamic> result(String expense) => {
        'start_date': '2024-02-01',
        'end_date': '2024-02-02',
        'totals': {
          'income': '0.00',
          'expenses': expense,
          'net_cash_flow': '-$expense',
        },
        'previous_totals': {
          'income': '0.00',
          'expenses': '0.00',
          'net_cash_flow': '0.00',
        },
        'trend': [],
        'category_breakdown': [],
        'wallet_breakdown': [],
        'comparison': {
          for (final kind in ['income', 'expenses', 'net_cash_flow'])
            kind: {'difference': '0.00', 'percent_change': null},
        },
      };
      latest.complete(json(result('123456789012345678.90')));
      await tester.pumpAndSettle();
      first.complete(json(result('1.00')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Net cash flow'), 200);
      expect(find.text('LKR 123,456,789,012,345,678.90'), findsOneWidget);
      expect(find.text('−LKR 123,456,789,012,345,678.90'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
