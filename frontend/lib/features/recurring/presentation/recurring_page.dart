import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../core/network/api_client.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../dashboard/presentation/dashboard_controller.dart'
    show dashboardError;
import '../../dashboard/presentation/dashboard_widgets.dart';
import '../../incomes/data/income_choices.dart';
import '../../incomes/data/income_repository.dart'
    show calendarDate, colomboToday, incomeOperationKey;
import '../../wallets/data/wallet_repository.dart';
import '../data/recurring_repository.dart';

class RecurringPage extends StatefulWidget {
  const RecurringPage(
    this.auth,
    this.repository,
    this.incomeChoices,
    this.expenseChoices, {
    this.id,
    super.key,
  });
  final AuthController auth;
  final RecurringRepository repository;
  final IncomeChoiceLoader incomeChoices, expenseChoices;
  final String? id;

  @override
  State<RecurringPage> createState() => _RecurringPageState();
}

class _RecurringPageState extends State<RecurringPage> with RefreshOnReturn {
  List<Schedule> items = [];
  List<Occurrence> occurrences = [];
  Schedule? schedule;
  int? next;
  bool due = false, busy = false, loading = true;
  int generation = 0;
  String? error;

  @override
  Future<void> reload() => _load(0);

  Future<void> _load(int offset) async {
    final revision = ++generation;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final id = widget.id;
      if (id == null) {
        final page = await widget.auth.authenticatedRead(
          (access) => widget.repository.list(access, due, offset),
        );
        if (!mounted || revision != generation) return;
        setState(() {
          items = offset == 0 ? page.items : [...items, ...page.items];
          next = page.next;
        });
      } else {
        final (record, history) = await (
          widget.auth.authenticatedRead(
            (access) => widget.repository.get(access, id),
          ),
          widget.auth.authenticatedRead(
            (access) => widget.repository.history(access, id, offset),
          ),
        ).wait;
        if (!mounted || revision != generation) return;
        setState(() {
          schedule = record;
          occurrences = offset == 0
              ? history.items
              : [...occurrences, ...history.items];
          next = history.next;
        });
      }
    } catch (failure) {
      if (mounted && revision == generation) {
        setState(() => error = dashboardError(failure));
      }
    } finally {
      if (mounted && revision == generation) {
        setState(() => loading = false);
      }
    }
  }

  Future<void> _mutate(Future<void> Function(String) action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.auth.authenticatedMutation(action);
      if (mounted) {
        await reload();
      }
    } catch (failure) {
      if (mounted) {
        setState(() => error = dashboardError(failure));
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _edit([Schedule? current]) async {
    final data = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _ScheduleDialog(
        widget.auth,
        widget.incomeChoices,
        widget.expenseChoices,
        current,
      ),
    );
    if (!mounted || data == null) return;
    await _mutate((access) => widget.repository.save(access, current, data));
  }

  Future<void> _execute(PendingOccurrence operation) async {
    final existing = widget.repository.pending;
    final owner = widget.auth.user?.id;
    if (busy || owner == null || (existing != null && existing != operation)) {
      return;
    }
    widget.repository.pending = operation;
    await _mutate((access) async {
      try {
        await widget.repository.execute(access, operation);
        if (widget.auth.user?.id == owner) {
          widget.repository.pending = null;
        }
      } catch (failure) {
        if (widget.auth.user?.id == owner &&
            existing == null &&
            failure is ApiFailure &&
            !failure.uncertain) {
          widget.repository.pending = null;
        }
        rethrow;
      }
    });
  }

  Future<void> _confirm(Schedule current, Endpoint? action) async {
    final submit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          action == null ? 'Record due occurrence?' : 'Cancel schedule?',
        ),
        content: Text(
          action == null
              ? 'Record ${current.kind.toLowerCase()} for ${current.next} and update the wallet.'
              : 'Previously recorded occurrences remain in your history.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Back'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (!mounted || submit != true) return;
    if (action == null) {
      await _execute((
        schedule: current.id,
        date: current.next!,
        key: incomeOperationKey(),
      ));
    } else {
      await _mutate(
        (access) => widget.repository.lifecycle(access, current, action),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = schedule;
    final pending = widget.repository.pending;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.id == null ? 'Recurring transactions' : 'Recurring schedule',
        ),
      ),
      body: RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (loading)
              const LinearProgressIndicator(
                semanticsLabel: 'Loading schedules',
              ),
            if (error case final message?) ...[
              AppErrorMessage(message),
              TextButton(onPressed: reload, child: const Text('Try again')),
            ],
            if (widget.id == null) ...[
              AppPrimaryButton(
                'New schedule',
                onPressed: busy ? null : () => _edit(),
              ),
              FilterChip(
                label: const Text('Due and overdue'),
                selected: due,
                onSelected: (value) {
                  setState(() {
                    due = value;
                    items = [];
                    next = null;
                  });
                  reload();
                },
              ),
              if (!loading && error == null && items.isEmpty)
                const Text('No schedules in this view.'),
              for (final item in items)
                Card(
                  child: ListTile(
                    title: Text(item.title),
                    subtitle: Text(_summary(item)),
                    onTap: () => context.push('/home/recurring/${item.id}'),
                  ),
                ),
            ],
            if (current != null) ...[
              Text(current.title, style: AppTypography.heading),
              Text(_summary(current)),
              if (current.note case final note?) Text(note),
              if (pending != null) ...[
                const Text('A previous occurrence request is unresolved.'),
                if (pending.schedule == current.id)
                  TextButton(
                    onPressed: busy ? null : () => _execute(pending),
                    child: const Text('Retry same operation'),
                  )
                else
                  TextButton(
                    onPressed: () =>
                        context.push('/home/recurring/${pending.schedule}'),
                    child: const Text('Open pending schedule'),
                  ),
              ],
              if (current.status == 'ACTIVE' || current.status == 'PAUSED')
                Wrap(
                  children: [
                    TextButton(
                      onPressed: busy ? null : () => _edit(current),
                      child: const Text('Edit schedule'),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => _mutate(
                              (access) => widget.repository.lifecycle(
                                access,
                                current,
                                current.status == 'ACTIVE'
                                    ? Endpoint.recurringPause
                                    : Endpoint.recurringResume,
                              ),
                            ),
                      child: Text(
                        current.status == 'ACTIVE' ? 'Pause' : 'Resume',
                      ),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => _confirm(current, Endpoint.recurringCancel),
                      child: const Text('Cancel schedule'),
                    ),
                    if (current.status == 'ACTIVE' &&
                        current.next != null &&
                        current.next!.compareTo(calendarDate(colomboToday())) <=
                            0)
                      AppPrimaryButton(
                        'Process due',
                        onPressed: busy || pending != null
                            ? null
                            : () => _confirm(current, null),
                      ),
                  ],
                ),
              financeHeading('Recorded occurrences'),
              if (!loading && occurrences.isEmpty)
                const Text('No occurrences recorded.'),
              for (final item in occurrences)
                ListTile(
                  title: Text(item.date),
                  subtitle: const Text('View financial record'),
                  onTap: () => context.push(item.route),
                ),
            ],
            if (next != null)
              TextButton(
                onPressed: loading ? null : () => _load(next!),
                child: const Text('Load more'),
              ),
          ],
        ),
      ),
    );
  }

  String _summary(Schedule item) => [
    'Planned ${item.kind.toLowerCase()}',
    walletMoney(item.amount),
    item.frequency.toLowerCase(),
    item.status.toLowerCase(),
    if (item.next != null) 'Next: ${item.next}',
  ].join(' · ');
}

class _ScheduleDialog extends StatefulWidget {
  const _ScheduleDialog(this.auth, this.incomes, this.expenses, this.schedule);
  final AuthController auth;
  final IncomeChoiceLoader incomes, expenses;
  final Schedule? schedule;

  @override
  State<_ScheduleDialog> createState() => _ScheduleDialogState();
}

class _ScheduleDialogState extends State<_ScheduleDialog> {
  final form = GlobalKey<FormState>();
  late final title = TextEditingController(text: widget.schedule?.title);
  late final note = TextEditingController(text: widget.schedule?.note);
  late final amount = TextEditingController(
    text: widget.schedule == null
        ? ''
        : walletMoney(widget.schedule!.amount)
              .replaceFirst('LKR ', '')
              .replaceAll(',', ''),
  );
  late String kind = widget.schedule?.kind ?? 'EXPENSE';
  late String frequency = widget.schedule?.frequency ?? 'MONTHLY';
  late String start = widget.schedule?.start ?? calendarDate(colomboToday());
  String? end;
  late String? wallet = widget.schedule?.wallet,
      category = widget.schedule?.category;
  late Future<IncomeChoices> choices = _choices();

  Future<IncomeChoices> _choices() =>
      (kind == 'INCOME' ? widget.incomes : widget.expenses).load(widget.auth);

  @override
  void dispose() {
    title.dispose();
    note.dispose();
    amount.dispose();
    super.dispose();
  }

  Future<void> _date(bool isEnd) async {
    final value = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(isEnd ? end ?? start : start),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (!mounted || value == null) return;
    setState(() {
      if (isEnd) {
        end = calendarDate(value);
      } else {
        start = calendarDate(value);
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.schedule == null ? 'New schedule' : 'Edit schedule'),
    scrollable: true,
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.schedule == null) ...[
            DropdownButtonFormField<String>(
              initialValue: kind,
              decoration: const InputDecoration(labelText: 'Transaction type'),
              items: [
                for (final value in ['INCOME', 'EXPENSE'])
                  DropdownMenuItem(value: value, child: Text(value)),
              ],
              onChanged: (value) => setState(() {
                kind = value!;
                wallet = category = null;
                choices = _choices();
              }),
            ),
            DropdownButtonFormField<String>(
              initialValue: frequency,
              decoration: const InputDecoration(labelText: 'Frequency'),
              items: [
                for (final value in ['DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'])
                  DropdownMenuItem(value: value, child: Text(value)),
              ],
              onChanged: (value) => setState(() => frequency = value!),
            ),
            TextButton(
              onPressed: () => _date(false),
              child: Text('Start: $start'),
            ),
            TextButton(
              onPressed: () => _date(true),
              child: Text(end == null ? 'Choose end date' : 'End: $end'),
            ),
            if (end != null)
              TextButton(
                onPressed: () => setState(() => end = null),
                child: const Text('Clear end date'),
              ),
          ],
          TextFormField(
            controller: title,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Title'),
            validator: (v) => v!.trim().isEmpty ? 'Enter a title.' : null,
          ),
          TextFormField(
            controller: amount,
            decoration: const InputDecoration(labelText: 'Amount (LKR)'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) =>
                validOpeningBalance(v!.trim()) && v.contains(RegExp(r'[1-9]'))
                ? null
                : 'Enter a positive amount.',
          ),
          TextFormField(
            controller: note,
            maxLength: 1000,
            decoration: const InputDecoration(labelText: 'Note'),
          ),
          FutureBuilder<IncomeChoices>(
            future: choices,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return TextButton(
                  onPressed: () => setState(() => choices = _choices()),
                  child: const Text('Retry wallet and category options'),
                );
              }
              if (!snapshot.hasData) {
                return const LinearProgressIndicator(
                  semanticsLabel: 'Loading wallet and category options',
                );
              }
              final data = snapshot.data!;
              return Column(
                children: [
                  _selector(
                    'Wallet',
                    wallet,
                    data.wallets,
                    (v) => setState(() => wallet = v),
                  ),
                  _selector(
                    'Category',
                    category,
                    data.categories,
                    (v) => setState(() => category = v),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () {
          if (!form.currentState!.validate() ||
              wallet == null ||
              category == null) {
            return;
          }
          Navigator.pop(context, <String, Object?>{
            'title': title.text.trim(),
            'amount': amount.text.trim(),
            'wallet_id': wallet,
            'category_id': category,
            'note': note.text.trim(),
            if (widget.schedule == null) ...{
              'kind': kind,
              'frequency': frequency,
              'start_date': start,
              'end_date': end,
            },
          });
        },
        child: const Text('Save schedule'),
      ),
    ],
  );

  Widget _selector(
    String label,
    String? selected,
    List<IncomeChoice> options,
    ValueChanged<String?> onChanged,
  ) => DropdownButtonFormField<String>(
    initialValue: options.any((option) => option.id == selected)
        ? selected
        : null,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final option in options)
        DropdownMenuItem(
          value: option.id,
          child: Text(option.name, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: onChanged,
    validator: (value) =>
        value == null ? 'Select a ${label.toLowerCase()}.' : null,
  );
}
