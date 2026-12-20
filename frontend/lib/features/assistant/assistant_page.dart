import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../auth/presentation/auth_controller.dart';

class AssistantPage extends StatefulWidget {
  const AssistantPage(this.auth, {super.key});
  final AuthController auth;

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends State<AssistantPage> {
  final input = TextEditingController();
  final scroll = ScrollController();
  final entries = <Map<String, dynamic>>[];
  final chats = <Map<String, dynamic>>[];
  String? chat, error, pending;
  bool busy = false, history = false;
  int? next;
  VoidCallback? retry;

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> call(
    Endpoint endpoint, {
    String? id,
    Map<String, dynamic>? body,
    int? offset,
  }) {
    final auth = widget.auth;
    Future<Map<String, dynamic>> request(String token) =>
        auth.repository.client.send(
          endpoint,
          bearer: token,
          conversationId: id,
          body: body,
          query: offset == null ? null : {'offset': '$offset'},
        );
    return endpoint == Endpoint.chats || endpoint == Endpoint.messages
        ? auth.authenticatedRead(request)
        : auth.authenticatedMutation(request);
  }

  Future<void> run(Future<void> Function() action, VoidCallback again) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      retry = null;
    });
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      retry = again;
      if (e is ApiFailure && e.status == 409 && chat != null) {
        error = 'Conversation changed. Reload messages or start a new chat.';
        retry = () => open(chat!);
      } else if (e is ApiFailure && e.status == 503) {
        error =
            'Assistant unavailable. Check server configuration or try later.';
      } else {
        error = e is ApiFailure ? e.message : 'Could not complete the request.';
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          pending = null;
        });
      }
    }
  }

  void bottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && scroll.hasClients) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
    }
  });

  void start() {
    setState(() {
      history = false;
      chat = null;
      entries.clear();
      input.clear();
      error = null;
      retry = null;
    });
  }

  void send() {
    final question = input.text.trim();
    if (busy || question.isEmpty) return;
    run(() async {
      setState(() => pending = question);
      bottom();
      if (chat == null) {
        final result = await call(Endpoint.createChat);
        if (!mounted) return;
        chat = result['id'] as String;
      }
      final result = await call(
        Endpoint.ask,
        id: chat,
        body: {'content': question, 'expected_turns': entries.length ~/ 2},
      );
      if (!mounted) return;
      entries.addAll((result['items'] as List).cast<Map<String, dynamic>>());
      input.clear();
      bottom();
    }, send);
  }

  void list([int offset = 0]) => run(() async {
    final result = await call(Endpoint.chats, offset: offset);
    if (!mounted) return;
    if (offset == 0) chats.clear();
    chats.addAll((result['items'] as List).cast<Map<String, dynamic>>());
    next = result['next_offset'] as int?;
    history = true;
  }, () => list(offset));

  void open(String id) => run(() async {
    final result = await call(Endpoint.messages, id: id);
    if (!mounted) return;
    entries
      ..clear()
      ..addAll((result['items'] as List).cast<Map<String, dynamic>>());
    chat = id;
    input.clear();
    history = false;
    bottom();
  }, () => open(id));

  Future<void> remove(String id) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete conversation?'),
        content: const Text(
          'All messages in this conversation will be permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    await run(() async {
      await call(Endpoint.deleteChat, id: id);
      if (!mounted) return;
      chats.removeWhere((c) => c['id'] == id);
      if (next != null) next = chats.length;
      if (chat == id) {
        chat = null;
        entries.clear();
        input.clear();
      }
    }, () => list());
  }

  Widget bubble(bool user, String content) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * .82,
        ),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: user ? colors.primary : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
        ),
        child: SelectableText(
          content,
          style: TextStyle(
            height: 1.45,
            color: user ? colors.onPrimary : colors.onSurface,
          ),
        ),
      ),
    );
  }

  Widget conversation() => ListView(
    controller: scroll,
    padding: const EdgeInsets.all(16),
    children: [
      if (entries.isEmpty && pending == null) ...[
        Icon(
          Icons.auto_awesome,
          size: 36,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 12),
        Text(
          'Ask about your finances',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        for (final question in [
          'How much did I spend this month?',
          'What is my highest spending category?',
          'Summarize my spending this month.',
          'How much income did I receive this month?',
          'Can I afford to spend LKR 5,000?',
          'How much money do I have available?',
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: OutlinedButton(
              onPressed: busy ? null : () => input.text = question,
              child: Text(question),
            ),
          ),
      ],
      for (final m in entries)
        bubble(m['role'] == 'user', m['content'] as String),
      if (pending != null) bubble(true, pending!),
    ],
  );

  Widget archive() => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      if (chats.isEmpty) const Text('No saved conversations.'),
      for (final c in chats)
        ListTile(
          leading: const Icon(Icons.chat_bubble_outline),
          title: Text(
            'Chat · ${DateTime.parse(c['updated_at']).toLocal().toString().split('.').first}',
          ),
          subtitle: Text(
            c['turns'] == 1 ? '1 question' : '${c['turns']} questions',
          ),
          onTap: busy ? null : () => open(c['id'] as String),
          trailing: IconButton(
            tooltip: 'Delete conversation',
            onPressed: busy ? null : () => remove(c['id'] as String),
            icon: const Icon(Icons.delete_outline),
          ),
        ),
      if (next != null)
        TextButton(
          onPressed: busy ? null : () => list(next!),
          child: const Text('Load more'),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(history ? 'Chat history' : 'AI Assistant'),
      actions: [
        IconButton(
          tooltip: history ? 'Return to chat' : 'Chat history',
          onPressed: busy
              ? null
              : () {
                  if (history) {
                    setState(() {
                      history = false;
                      error = null;
                    });
                    bottom();
                  } else {
                    list();
                  }
                },
          icon: Icon(history ? Icons.chat_outlined : Icons.history),
        ),
        IconButton(
          tooltip: 'New chat',
          onPressed: busy ? null : start,
          icon: const Icon(Icons.add_comment_outlined),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(child: history ? archive() : conversation()),
          if (busy) const LinearProgressIndicator(semanticsLabel: 'Loading'),
          if (error != null)
            Row(
              children: [
                Expanded(child: Text(error!)),
                TextButton(onPressed: retry, child: const Text('Retry')),
              ],
            ),
          if (!history)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Text(
                    'Questions and relevant financial details go to OpenAI. Chats are saved. Avoid sharing secrets.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  if (entries.length >= 100)
                    FilledButton(
                      onPressed: start,
                      child: const Text('Start a new chat'),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: input,
                            enabled: !busy,
                            maxLength: 600,
                            maxLines: 3,
                            minLines: 1,
                            decoration: const InputDecoration(
                              hintText: 'Ask a question',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        IconButton.filled(
                          tooltip: 'Send',
                          onPressed: busy ? null : send,
                          icon: const Icon(Icons.send),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
