import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../auth/presentation/auth_controller.dart';

const alertTypes = {
  'BUDGET_WARNING': 'Budget warnings',
  'BUDGET_LIMIT_REACHED': 'Budget limit reached',
  'BUDGET_EXCEEDED': 'Budget exceeded',
  'BILL_UPCOMING': 'Upcoming bills',
  'BILL_DUE': 'Bills due today',
  'BILL_OVERDUE': 'Overdue bills',
  'SAVINGS_MILESTONE': 'Savings milestones',
  'SAVINGS_COMPLETED': 'Completed savings goals',
  'RECURRING_DUE': 'Recurring transactions due',
  'RECURRING_OVERDUE': 'Overdue recurring transactions',
};

class FinancialAlert {
  FinancialAlert.fromJson(Map<String, dynamic> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      severity = data['severity'] as String,
      eventDate = data['event_date'] as String,
      entity = data['entity_type'] as String,
      entityId = data['entity_id'] as String,
      unread = data['read_at'] == null;

  final String id, title, severity, eventDate, entity, entityId;
  final bool unread;

  String? get destination {
    if (!RegExp(r'^[\da-fA-F]{8}(-[\da-fA-F]{4}){3}-[\da-fA-F]{12}$')
        .hasMatch(entityId)) {
      return null;
    }
    return switch (entity) {
      'BUDGET' => '/home/budgets/$entityId',
      'BILL' => '/home/bills/$entityId',
      'SAVINGS_GOAL' => '/home/savings/$entityId',
      'RECURRING_SCHEDULE' => '/home/recurring/$entityId',
      _ => null,
    };
  }
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage(this.auth, {super.key});
  final AuthController auth;

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  final List<FinancialAlert> _items = [];
  String? _type, _error;
  bool _unreadOnly = false, _busy = false;
  int? _next, _syncOffset;
  int _unread = 0;
  ApiClient get _api => widget.auth.repository.client;

  @override
  void initState() {
    super.initState();
    _load(sync: true);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        _error = error is ApiFailure
            ? error.message
            : 'Could not load notifications.';
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load({int offset = 0, bool sync = false, int syncOffset = 0}) =>
      _run(() async {
        if (sync) {
          final result = await widget.auth.authenticatedMutation(
            (token) => _api.send(
              Endpoint.syncNotifications,
              bearer: token,
              query: {'offset': '$syncOffset'},
            ),
          );
          if (mounted) _syncOffset = result['next_offset'] as int?;
        }
        await _fetch(offset);
      });

  Future<void> _fetch(int offset) async {
    final page = await widget.auth.authenticatedRead(
      (token) => _api.send(
        Endpoint.notifications,
        bearer: token,
        query: {
          'type': ?_type,
          if (_unreadOnly) 'unread': 'true',
          'offset': '$offset',
        },
      ),
    );
    if (!mounted) return;
    final unread = await widget.auth.authenticatedRead(
      (token) => _api.send(Endpoint.unreadNotifications, bearer: token),
    );
    if (!mounted) return;
    if (offset == 0) _items.clear();
    final seen = _items.map((item) => item.id).toSet();
    _items.addAll(
      (page['items'] as List)
          .map((row) => FinancialAlert.fromJson(row as Map<String, dynamic>))
          .where((item) => seen.add(item.id)),
    );
    _next = page['next_offset'] as int?;
    _unread = unread['unread_count'] as int;
  }

  Future<void> _mark(FinancialAlert? alert) => _run(() async {
    await widget.auth.authenticatedMutation(
      (token) => _api.send(
        alert == null
            ? Endpoint.readAllNotifications
            : Endpoint.readNotification,
        bearer: token,
        notificationId: alert?.id,
      ),
    );
    if (mounted) await _fetch(0);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Notifications'),
      actions: [
        IconButton(
          tooltip: 'Notification preferences',
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => context.push('/home/settings'),
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: () => _load(sync: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '$_unread unread',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _busy || _unread == 0 ? null : () => _mark(null),
                child: const Text('Mark all as read'),
              ),
              FilterChip(
                label: const Text('Unread only'),
                selected: _unreadOnly,
                onSelected: _busy
                    ? null
                    : (value) {
                        _unreadOnly = value;
                        _load();
                      },
              ),
            ],
          ),
          DropdownButtonFormField<String>(
            initialValue: _type ?? '',
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Alert type'),
            items: [
              const DropdownMenuItem(value: '', child: Text('All alerts')),
              for (final entry in alertTypes.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    _type = value == '' ? null : value;
                    _load();
                  },
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error case final error?) ...[
            Text(error),
            TextButton(
              onPressed: () => _load(sync: true),
              child: const Text('Retry'),
            ),
          ],
          if (!_busy && _items.isEmpty && _error == null)
            const ListTile(title: Text('No notifications to show.')),
          for (final alert in _items)
            Card(
              child: ListTile(
                leading: Icon(
                  alert.severity == 'CRITICAL'
                      ? Icons.error_outline
                      : alert.severity == 'WARNING'
                      ? Icons.warning_amber
                      : Icons.info_outline,
                ),
                title: Text(alert.title),
                subtitle: Text(
                  '${alert.unread ? "Unread" : "Read"} · ${alert.severity.toLowerCase()} · ${alert.eventDate}',
                ),
                onTap: _busy || alert.destination == null
                    ? null
                    : () => context.push(alert.destination!),
                trailing: alert.unread
                    ? IconButton(
                        tooltip: 'Mark as read',
                        icon: const Icon(Icons.done),
                        onPressed: _busy ? null : () => _mark(alert),
                      )
                    : null,
              ),
            ),
          if (_next case final next?)
            TextButton(
              onPressed: _busy ? null : () => _load(offset: next),
              child: const Text('Older notifications'),
            ),
          if (_syncOffset case final next?)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _load(sync: true, syncOffset: next),
              child: const Text('Check more financial records'),
            ),
        ],
      ),
    ),
  );
}
