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
import '../data/bill_repository.dart';

class BillsPage extends StatefulWidget {
  const BillsPage(
    this.auth,
    this.repository,
    this.choices, {
    this.id,
    super.key,
  });
  final AuthController auth;
  final BillRepository repository;
  final IncomeChoiceLoader choices;
  final String? id;

  @override
  State<BillsPage> createState() => _BillsPageState();
}

class _BillsPageState extends State<BillsPage> with RefreshOnReturn {
  List<Bill> items = [];
  List<BillPayment> payments = [];
  BillSummary? summary;
  Bill? current;
  String? status, error;
  int? next;
  int generation = 0;
  bool loading = true, busy = false;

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
            (access) => widget.repository.list(access, status, offset),
          ),
          widget.auth.authenticatedRead(widget.repository.summary),
        ).wait;
        if (!mounted || revision != generation) return;
        setState(() {
          items = offset == 0 ? page.items : [...items, ...page.items];
          summary = totals;
          next = page.next;
        });
      } else {
        final (bill, history) = await (
          widget.auth.authenticatedRead(
            (access) => widget.repository.get(access, id),
          ),
          widget.auth.authenticatedRead(
            (access) => widget.repository.payments(access, id),
          ),
        ).wait;
        if (!mounted || revision != generation) return;
        setState(() {
          current = bill;
          payments = history;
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

  Future<void> _edit([Bill? bill]) async {
    final data = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) =>
          _BillDialog(widget.choices.load(widget.auth), bill, false),
    );
    if (!mounted || data == null) return;
    await _mutate((access) => widget.repository.save(access, bill, data));
  }

  Future<void> _cancel(Bill bill) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel unpaid bill?'),
        content: const Text(
          'This removes the bill from outstanding obligations.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Back'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel bill'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    await _mutate((access) => widget.repository.cancel(access, bill));
  }

  Future<void> _pay(Bill bill) async {
    final body = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _BillDialog(widget.choices.load(widget.auth), bill, true),
    );
    if (!mounted || body == null) return;
    await _submit((id: bill.id, key: incomeOperationKey(), data: body));
  }

  Future<void> _submit(PendingBillPayment payment) async {
    final existing = widget.repository.pending;
    final owner = widget.auth.user?.id;
    if (busy || owner == null || (existing != null && existing != payment)) {
      return;
    }
    widget.repository.pending = payment;
    await _mutate((access) async {
      try {
        await widget.repository.pay(access, payment);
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

  @override
  Widget build(BuildContext context) {
    final bill = current;
    final pending = widget.repository.pending;
    return Scaffold(
      appBar: AppBar(title: Text(widget.id == null ? 'Bills' : 'Bill details')),
      body: RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (loading)
              const LinearProgressIndicator(semanticsLabel: 'Loading bills'),
            if (error case final message?) ...[
              AppErrorMessage(message),
              TextButton(onPressed: reload, child: const Text('Try again')),
            ],
            if (widget.id == null) ...[
              if (summary case final totals?)
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FinanceAmount(
                        'Outstanding bills',
                        totals.outstanding,
                        AppColors.gold,
                      ),
                      Text(
                        '${totals.upcoming} upcoming · ${totals.today} due today · ${totals.overdue} overdue',
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: AppSpacing.sm),
              AppPrimaryButton(
                'New bill',
                onPressed: busy ? null : () => _edit(),
              ),
              DropdownButtonFormField<String>(
                initialValue: status,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Status'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('All bills')),
                  for (final value in const [
                    'UPCOMING',
                    'DUE_TODAY',
                    'OVERDUE',
                    'PAID',
                    'CANCELLED',
                  ])
                    DropdownMenuItem(value: value, child: Text(_label(value))),
                ],
                onChanged: (value) {
                  setState(() {
                    status = value;
                    items = [];
                    next = null;
                  });
                  reload();
                },
              ),
              if (!loading && error == null && items.isEmpty)
                const Text('No bills in this view.'),
              for (final item in items)
                Card(
                  child: ListTile(
                    title: Text(item.title),
                    subtitle: Text(_summary(item)),
                    onTap: () => context.push('/home/bills/${item.id}'),
                  ),
                ),
            ],
            if (bill != null) ...[
              Text(bill.title, style: AppTypography.heading),
              Text(_summary(bill)),
              if (bill.provider case final provider?) Text(provider),
              if (bill.description case final description?) Text(description),
              if (pending != null) ...[
                const Text('A previous payment request is unresolved.'),
                if (pending.id == bill.id)
                  TextButton(
                    onPressed: busy ? null : () => _submit(pending),
                    child: const Text('Retry same payment'),
                  )
                else
                  TextButton(
                    onPressed: () => context.push('/home/bills/${pending.id}'),
                    child: const Text('Open pending bill'),
                  ),
              ],
              if (bill.unpaid)
                Wrap(
                  children: [
                    TextButton(
                      onPressed: busy ? null : () => _edit(bill),
                      child: const Text('Edit bill'),
                    ),
                    TextButton(
                      onPressed: busy || pending != null
                          ? null
                          : () => _pay(bill),
                      child: const Text('Record payment'),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => _cancel(bill),
                      child: const Text('Cancel bill'),
                    ),
                  ],
                ),
              financeHeading('Payment history'),
              if (!loading && payments.isEmpty)
                const Text('No payment recorded.'),
              for (final item in payments)
                ListTile(
                  title: Text(walletMoney(item.amount)),
                  subtitle: Text('Paid ${item.date} · View expense'),
                  onTap: () => context.push('/home/expenses/${item.expense}'),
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

  static String _label(String value) => switch (value) {
    'DUE_TODAY' => 'Due today',
    'OVERDUE' => 'Overdue',
    'UPCOMING' => 'Upcoming',
    'PAID' => 'Paid',
    _ => 'Cancelled',
  };

  String _summary(Bill item) =>
      '${_label(item.state)} · Due ${item.due} · ${walletMoney(item.amount)}';
}

class _BillDialog extends StatefulWidget {
  const _BillDialog(this.options, this.bill, this.payment);
  final Future<IncomeChoices> options;
  final Bill? bill;
  final bool payment;
  @override
  State<_BillDialog> createState() => _BillDialogState();
}

class _BillDialogState extends State<_BillDialog> {
  final form = GlobalKey<FormState>();
  late final title = TextEditingController(text: widget.bill?.title);
  late final provider = TextEditingController(text: widget.bill?.provider);
  late final description = TextEditingController(
    text: widget.payment ? null : widget.bill?.description,
  );
  late final amount = TextEditingController(
    text: widget.bill == null
        ? ''
        : walletMoney(widget.bill!.amount)
              .replaceFirst('LKR ', '')
              .replaceAll(',', ''),
  );
  late String date = widget.payment
      ? calendarDate(colomboToday())
      : widget.bill?.due ?? calendarDate(colomboToday());
  late String? wallet = widget.bill?.wallet, category = widget.bill?.category;

  @override
  void dispose() {
    title.dispose();
    provider.dispose();
    description.dispose();
    amount.dispose();
    super.dispose();
  }

  Future<void> _date() async {
    final value = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(date),
      firstDate: DateTime(1),
      lastDate: widget.payment ? colomboToday() : DateTime(9999, 12, 31),
    );
    if (mounted && value != null) {
      setState(() => date = calendarDate(value));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.payment
          ? 'Record full payment'
          : widget.bill == null
          ? 'New bill'
          : 'Edit bill',
    ),
    scrollable: true,
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.payment) ...[
            FinanceAmount('Payment', widget.bill!.amount, AppColors.gold),
            const Text('This records a payment you made and adds one expense.'),
          ] else ...[
            TextFormField(
              controller: title,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Bill title'),
              validator: (v) => v!.trim().isEmpty ? 'Enter a title.' : null,
            ),
            TextFormField(
              controller: provider,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Provider'),
            ),
            TextFormField(
              controller: amount,
              decoration: const InputDecoration(labelText: 'Amount (LKR)'),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (v) =>
                  validOpeningBalance(v!.trim()) && v.contains(RegExp(r'[1-9]'))
                  ? null
                  : 'Enter a positive amount.',
            ),
          ],
          TextFormField(
            controller: description,
            maxLength: 1000,
            decoration: InputDecoration(
              labelText: widget.payment ? 'Payment note' : 'Description',
            ),
          ),
          TextButton(
            onPressed: _date,
            child: Text(
              widget.payment ? 'Payment date: $date' : 'Due date: $date',
            ),
          ),
          FutureBuilder<IncomeChoices>(
            future: widget.options,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text(
                  'Wallet and category options are unavailable.',
                );
              }
              if (!snapshot.hasData) {
                return const LinearProgressIndicator(
                  semanticsLabel: 'Loading wallet and category options',
                );
              }
              final options = snapshot.data!;
              return Column(
                children: [
                  _select(
                    widget.payment ? 'Payment wallet' : 'Preferred wallet',
                    wallet,
                    options.wallets,
                    !widget.payment,
                    (v) => setState(() => wallet = v),
                  ),
                  if (widget.payment && options.balances[wallet] != null)
                    FinanceAmount(
                      'Available to spend',
                      options.balances[wallet]!,
                      AppColors.text,
                    ),
                  if (!widget.payment)
                    _select(
                      'Expense category',
                      category,
                      options.categories,
                      false,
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
        child: const Text('Back'),
      ),
      TextButton(
        onPressed: () {
          if (!form.currentState!.validate() ||
              (widget.payment ? wallet == null : category == null)) {
            return;
          }
          final info = description.text.trim();
          Navigator.pop(
            context,
            widget.payment
                ? <String, Object?>{
                    'expected_version': widget.bill!.version,
                    'wallet_id': wallet,
                    'payment_date': date,
                    'note': info,
                  }
                : <String, Object?>{
                    'title': title.text.trim(),
                    'amount': amount.text.trim(),
                    'due_date': date,
                    'provider': provider.text.trim().isEmpty
                        ? null
                        : provider.text.trim(),
                    'description': info,
                    'category_id': category,
                    'preferred_wallet_id': wallet,
                  },
          );
        },
        child: Text(widget.payment ? 'Confirm payment' : 'Save bill'),
      ),
    ],
  );

  Widget _select(
    String label,
    String? selected,
    List<IncomeChoice> options,
    bool optional,
    ValueChanged<String?> change,
  ) => DropdownButtonFormField<String>(
    initialValue: options.any((option) => option.id == selected)
        ? selected
        : null,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      if (optional)
        const DropdownMenuItem(value: null, child: Text('No preference')),
      for (final option in options)
        DropdownMenuItem(
          value: option.id,
          child: Text(option.name, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: change,
    validator: (value) => optional || value != null ? null : 'Choose a value.',
  );
}
