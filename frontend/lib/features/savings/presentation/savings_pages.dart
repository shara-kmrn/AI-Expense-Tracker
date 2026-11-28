import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../core/network/api_client.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../categories/presentation/category_style.dart';
import '../../dashboard/presentation/dashboard_controller.dart'
    show dashboardError;
import '../../dashboard/presentation/dashboard_widgets.dart';
import '../../incomes/data/income_repository.dart'
    show calendarDate, colomboToday, incomeOperationKey;
import '../../transfers/data/transfer_repository.dart';
import '../../wallets/data/wallet_repository.dart';
import '../data/savings_repository.dart';

class SavingsPage extends StatefulWidget {
  const SavingsPage(
    this.auth,
    this.repository,
    this.wallets, {
    this.id,
    super.key,
  });
  final AuthController auth;
  final SavingsRepository repository;
  final TransferRepository wallets;
  final String? id;

  @override
  State<SavingsPage> createState() => _SavingsPageState();
}

class _SavingsPageState extends State<SavingsPage> with RefreshOnReturn {
  SavingsSummary? summary;
  SavingsGoal? goal;
  List<SavingsGoal> items = [];
  List<SavingsMovement> movements = [];
  int? next;
  int generation = 0;
  bool archived = false, loading = true, busy = false;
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
        final (page, totals) = await (
          widget.auth.authenticatedRead(
            (access) => widget.repository.list(access, archived, offset),
          ),
          ifSummary(offset),
        ).wait;
        if (!mounted || generation != revision) return;
        setState(() {
          items = offset == 0 ? page.items : [...items, ...page.items];
          summary = totals ?? summary;
          next = page.next;
        });
      } else {
        final (record, page) = await (
          widget.auth.authenticatedRead(
            (access) => widget.repository.goal(access, id),
          ),
          widget.auth.authenticatedRead(
            (access) => widget.repository.history(access, id, offset),
          ),
        ).wait;
        if (!mounted || generation != revision) return;
        setState(() {
          goal = record;
          movements = offset == 0 ? page.items : [...movements, ...page.items];
          next = page.next;
        });
      }
    } catch (failure) {
      if (mounted && generation == revision) {
        setState(() => error = dashboardError(failure));
      }
    } finally {
      if (mounted && generation == revision) setState(() => loading = false);
    }
  }

  Future<SavingsSummary?> ifSummary(int offset) async => offset == 0
      ? widget.auth.authenticatedRead(widget.repository.summary)
      : null;

  Future<void> _mutate(Future<void> Function(String) action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.auth.authenticatedMutation(action);
      if (mounted) await reload();
    } catch (failure) {
      if (mounted) setState(() => error = dashboardError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _edit([SavingsGoal? editing]) async {
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _GoalDialog(editing),
    );
    if (!mounted || fields == null) return;
    await _mutate((access) => widget.repository.save(access, fields, editing));
  }

  Future<void> _archive(SavingsGoal current) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Archive goal?'),
        content: const Text(
          'Release all reserved funds before archiving. Movement history stays available.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    await _mutate((access) => widget.repository.archive(access, current));
  }

  Future<void> _submit(SavingsPending movement) async {
    final owner = widget.auth.user?.id;
    final existing = widget.repository.pending;
    if (busy || owner == null || (existing != null && existing != movement)) {
      return;
    }
    widget.repository.pending = movement;
    await _mutate((access) async {
      try {
        await widget.repository.move(access, movement);
        if (widget.auth.user?.id == owner) widget.repository.pending = null;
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

  Future<void> _startMovement(SavingsGoal current, bool release) async {
    if (busy || widget.repository.pending != null) return;
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) =>
          _MovementDialog(widget.wallets.walletOptions(widget.auth), release),
    );
    if (!mounted || values == null) return;
    await _submit((
      goalId: current.id,
      key: incomeOperationKey(),
      release: release,
      body: values,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final current = goal;
    final pending = widget.repository.pending;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.id == null ? 'Savings goals' : 'Savings goal details',
        ),
      ),
      body: RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            if (loading)
              const LinearProgressIndicator(semanticsLabel: 'Loading savings'),
            if (error case final message?) ...[
              AppErrorMessage(message),
              TextButton(onPressed: reload, child: const Text('Try again')),
            ],
            if (widget.id == null) ...[
              if (summary case final totals?)
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FinanceAmount(
                        'Total wallet balance',
                        totals.total,
                        AppColors.text,
                      ),
                      FinanceAmount(
                        'Reserved savings',
                        totals.reserved,
                        AppColors.gold,
                      ),
                      FinanceAmount(
                        'Available to spend',
                        totals.available,
                        AppColors.success,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: AppSpacing.sm),
              AppPrimaryButton(
                'New savings goal',
                onPressed: busy ? null : () => _edit(),
              ),
              FilterChip(
                label: const Text('Archived goals'),
                selected: archived,
                onSelected: (value) {
                  setState(() {
                    archived = value;
                    items = [];
                    next = null;
                  });
                  reload();
                },
              ),
              if (!loading && error == null && items.isEmpty)
                const Text('No savings goals in this view.'),
              for (final item in items)
                InkWell(
                  onTap: () => context.push('/home/savings/${item.id}'),
                  child: _GoalCard(item),
                ),
            ],
            if (current != null) ...[
              _GoalCard(current),
              const Text(
                'Savings set aside money in your wallet. Your total wallet balance stays the same.',
              ),
              if (pending != null) ...[
                const Text('A previous savings request is unresolved.'),
                if (pending.goalId == current.id)
                  TextButton(
                    onPressed: busy ? null : () => _submit(pending),
                    child: const Text('Retry same operation'),
                  )
                else
                  TextButton(
                    onPressed: () =>
                        context.push('/home/savings/${pending.goalId}'),
                    child: const Text('Open pending savings goal'),
                  ),
              ],
              if (current.status != 'ARCHIVED')
                Wrap(
                  children: [
                    TextButton(
                      onPressed: busy ? null : () => _edit(current),
                      child: const Text('Edit goal'),
                    ),
                    TextButton(
                      onPressed:
                          busy ||
                              pending != null ||
                              current.remaining == BigInt.zero
                          ? null
                          : () => _startMovement(current, false),
                      child: const Text('Contribute'),
                    ),
                    TextButton(
                      onPressed:
                          busy ||
                              pending != null ||
                              current.allocated == BigInt.zero
                          ? null
                          : () => _startMovement(current, true),
                      child: const Text('Release savings'),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => _archive(current),
                      child: const Text('Archive goal'),
                    ),
                  ],
                ),
              financeHeading('Contribution and release history'),
              if (!loading && movements.isEmpty)
                const Text('No movements for this goal.'),
              for (final entry in movements)
                ListTile(
                  title: Text(
                    entry.kind == 'CONTRIBUTION' ? 'Contribution' : 'Release',
                  ),
                  subtitle: Text([entry.date, ?entry.note].join(' · ')),
                  trailing: Text(walletMoney(entry.amount)),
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
}

class _GoalCard extends StatelessWidget {
  const _GoalCard(this.goal);
  final SavingsGoal goal;

  @override
  Widget build(BuildContext context) => AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            CategoryBadge(goal.icon, goal.color),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(goal.name, style: AppTypography.section)),
          ],
        ),
        Text(
          goal.status == 'ACTIVE'
              ? 'Active'
              : goal.status == 'COMPLETED'
              ? 'Completed'
              : 'Archived',
        ),
        if (goal.description case final description?) Text(description),
        if (goal.targetDate case final targetDate?)
          Text('Target date: $targetDate'),
        FinanceAmount('Target', goal.target, AppColors.text),
        FinanceAmount('Allocated', goal.allocated, AppColors.gold),
        FinanceBar(goal.allocated, goal.target, AppColors.gold),
        FinanceAmount('Remaining', goal.remaining, AppColors.text),
      ],
    ),
  );
}

bool _positive(String value) =>
    validOpeningBalance(value) && value.contains(RegExp(r'[1-9]'));

class _GoalDialog extends StatefulWidget {
  const _GoalDialog(this.goal);
  final SavingsGoal? goal;
  @override
  State<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<_GoalDialog> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.goal?.name);
  late final description = TextEditingController(
    text: widget.goal?.description,
  );
  late final target = TextEditingController(
    text: widget.goal == null
        ? ''
        : walletMoney(widget.goal!.target)
              .replaceFirst('LKR ', '')
              .replaceAll(',', ''),
  );
  late String? date = widget.goal?.targetDate;
  late String icon = widget.goal?.icon ?? 'wallet';
  late String color = widget.goal?.color ?? '#D4AF37';

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.goal == null ? 'New savings goal' : 'Edit savings goal'),
    scrollable: true,
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: name,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Goal name'),
            validator: (v) => v!.trim().isEmpty ? 'Enter a name.' : null,
          ),
          TextFormField(
            controller: description,
            maxLength: 1000,
            decoration: const InputDecoration(labelText: 'Description'),
          ),
          TextFormField(
            controller: target,
            decoration: const InputDecoration(labelText: 'Target (LKR)'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) =>
                _positive(v!.trim()) ? null : 'Enter a positive target.',
          ),
          TextButton(
            onPressed: () async {
              final value = await showDatePicker(
                context: context,
                initialDate: date == null
                    ? colomboToday()
                    : DateTime.parse(date!),
                firstDate: DateTime(1),
                lastDate: DateTime(9999, 12, 31),
              );
              if (mounted && value != null) {
                setState(() => date = calendarDate(value));
              }
            },
            child: Text(date ?? 'Choose target date'),
          ),
          if (date != null)
            TextButton(
              onPressed: () => setState(() => date = null),
              child: const Text('Clear date'),
            ),
          DropdownButtonFormField<String>(
            initialValue: icon,
            decoration: const InputDecoration(labelText: 'Icon'),
            items: [
              for (final value in {icon, 'wallet', 'home', 'gift'})
                DropdownMenuItem(value: value, child: Text(value)),
            ],
            onChanged: (value) => setState(() => icon = value!),
          ),
          DropdownButtonFormField<String>(
            initialValue: color,
            decoration: const InputDecoration(labelText: 'Color'),
            items: [
              for (final value in {color, '#D4AF37', '#4ADE80', '#E8D5A3'})
                DropdownMenuItem(value: value, child: Text(value)),
            ],
            onChanged: (value) => setState(() => color = value!),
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
          if (form.currentState!.validate()) {
            Navigator.pop(context, <String, Object?>{
              'name': name.text.trim(),
              'description': description.text.trim(),
              'target': target.text.trim(),
              'target_date': date,
              'icon': icon,
              'color': color,
            });
          }
        },
        child: const Text('Save goal'),
      ),
    ],
  );
}

class _MovementDialog extends StatefulWidget {
  const _MovementDialog(this.wallets, this.release);
  final Future<List<WalletRecord>> wallets;
  final bool release;
  @override
  State<_MovementDialog> createState() => _MovementDialogState();
}

class _MovementDialogState extends State<_MovementDialog> {
  final amount = TextEditingController();
  final form = GlobalKey<FormState>();
  WalletRecord? wallet;

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.release ? 'Release savings' : 'Contribute savings'),
    scrollable: true,
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FutureBuilder<List<WalletRecord>>(
            future: widget.wallets,
            builder: (context, data) {
              if (data.hasError) {
                return const Text(
                  'Wallets are unavailable. Close and try again.',
                );
              }
              if (!data.hasData) {
                return const LinearProgressIndicator(
                  semanticsLabel: 'Loading wallets',
                );
              }
              return DropdownButtonFormField<WalletRecord>(
                initialValue: wallet,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Wallet'),
                items: [
                  for (final item in data.data!)
                    DropdownMenuItem(
                      value: item,
                      child: Text(item.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) => setState(() => wallet = value),
                validator: (value) => value == null ? 'Select a wallet.' : null,
              );
            },
          ),
          if (wallet case final selected?)
            FinanceAmount(
              'Available to spend',
              selected.available,
              AppColors.text,
            ),
          TextFormField(
            controller: amount,
            decoration: const InputDecoration(labelText: 'Amount (LKR)'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) =>
                _positive(v!.trim()) ? null : 'Enter a positive amount.',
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
          if (form.currentState!.validate() && wallet != null) {
            Navigator.pop(context, <String, Object?>{
              'wallet_id': wallet!.id,
              'amount': amount.text.trim(),
            });
          }
        },
        child: const Text('Confirm'),
      ),
    ],
  );
}
