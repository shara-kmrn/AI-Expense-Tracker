import 'dart:async';

import 'package:expense_tracker/app/theme.dart';
import 'package:expense_tracker/core/storage/session_store.dart';
import 'package:expense_tracker/features/assistant/assistant_page.dart';
import 'package:expense_tracker/features/auth/presentation/auth_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'auth_test.dart' show profile, repo, tokens;
import 'incomes_test.dart' show json;

void main() {
  testWidgets('send once, retry, start fresh, reopen and delete chat', (
    tester,
  ) async {
    const id = '00000000-0000-4000-8000-000000000001';
    final chat = {'id': id, 'turns': 1, 'updated_at': '2026-01-01T10:00:00Z'};
    final messages = {
      'items': [
        {'role': 'user', 'content': 'My balance?'},
        {'role': 'assistant', 'content': 'Available LKR 25.00'},
      ],
    };
    final first = Completer<http.Response>();
    var sends = 0;
    var deleted = false;
    final auth = AuthController(
      repo((request) {
        final path = request.url.path;
        if (path.endsWith('/login')) return tokens();
        if (path.endsWith('/me')) return profile();
        if (path.endsWith('/conversations')) {
          return request.method == 'POST'
              ? json(chat, 201)
              : json({
                  'items': [chat],
                });
        }
        if (path.endsWith('/messages')) {
          if (request.method == 'GET') return json(messages);
          sends++;
          return sends == 1 ? first.future : json(messages, 201);
        }
        if (request.method == 'DELETE' && path.endsWith(id)) {
          deleted = true;
          return http.Response('', 204);
        }
        return json({}, 404);
      }),
      MemorySessionStore(),
    );
    addTearDown(auth.dispose);
    await auth.login('fixture@example.com', 'fixture');
    await tester.pumpWidget(
      MaterialApp(theme: darkTheme(), home: AssistantPage(auth)),
    );
    expect(find.text('Ask about your finances'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'My balance?');
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('Send'));
    expect(sends, 1);
    first.complete(json({}, 503));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(sends, 2);
    expect(find.text('Available LKR 25.00'), findsOneWidget);
    Future<void> press(String tooltip) async {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
    }

    await press('New chat');
    expect(find.text('Available LKR 25.00'), findsNothing);
    await press('Chat history');
    await tester.tap(find.text('1 question'));
    await tester.pumpAndSettle();
    expect(find.text('Available LKR 25.00'), findsOneWidget);
    await press('Chat history');
    await press('Delete conversation');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
    expect(find.text('No saved conversations.'), findsOneWidget);
  });
}
