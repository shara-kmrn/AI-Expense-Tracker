import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../categories/data/category_repository.dart';
import '../../dashboard/presentation/dashboard_controller.dart'
    show dashboardError;
import '../../dashboard/presentation/dashboard_widgets.dart';
import '../../incomes/data/income_repository.dart'
    show calendarDate, colomboToday;
import '../../wallets/data/wallet_repository.dart';
import '../data/budget_repository.dart';

class BudgetsPage extends StatefulWidget {
  const BudgetsPage(this.auth, this.repository, this.categories, {super.key});
  final AuthController auth;
  final BudgetRepository repository;
  final CategoryRepository categories;

  @override
  State<BudgetsPage> createState() => _BudgetsPageState();
}

class _BudgetsPageState extends State<BudgetsPage> {
  var month = calendarDate(colomboToday()).substring(0, 7);
  var history = false;
  var archived = false;
  var loading = true;
  String? error;
  int? next;
  int revision = 0;
  var items = <Budget>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({int offset = 0}) async {
    final request = ++revision;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final page = await widget.auth.authenticatedRead(
        (access) => widget.repository.list(
          access,
          month: history ? null : month,
          archived: archived,
          offset: offset,
        ),
      );
      if (!mounted || revision != request) return;
      setState(() {
        items = offset == 0 ? page.items : [...items, ...page.items];
        next = page.next;
        loading = false;
      });
    } catch (failure) {
      if (!mounted || revision != request) return;
      setState(() {
        loading = false;
        error = dashboardError(failure);
      });
    }
  }

  void _filter(VoidCallback update) {
    setState(() {
      update();
      items = [];
      next = null;
    });
    _load();
  }

  void _shift(int delta) {
    final old = DateTime.parse('$month-01');
    final selected = DateTime(old.year, old.month + delta);
    _filter(() => month = calendarDate(selected).substring(0, 7));
  }

  Future<void> _edit([Budget? current]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _BudgetForm(
          widget.auth,
          widget.repository,
          widget.categories,
          month,
          current,
        ),
      ),
    );
    if (mounted && saved == true) await _load();
  }

  Future<void> _archive(Budget budget) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Archive budget?'),
        content: const Text(
          'The budget moves to history. Recorded expenses stay unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Archive budget'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    try {
      await widget.auth.authenticatedMutation(
        (access) => widget.repository.archive(access, budget),
      );
      if (mounted) await _load();
    } catch (failure) {
      if (mounted) setState(() => error = dashboardError(failure));
    }
  }

  Future<void> _details(Budget budget) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _BudgetCard(budget),
              if (!budget.archived)
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, 'edit'),
                      child: const Text('Edit budget'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, 'archive'),
                      child: const Text('Archive budget'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'edit') {
      await _edit(budget);
    } else {
      await _archive(budget);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Budgets')),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          if (!history)
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  onPressed: () => _shift(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    MaterialLocalizations.of(context)
                        .formatMonthYear(DateTime.parse('$month-01')),
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  onPressed: () => _shift(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              FilterChip(
                label: const Text('All months'),
                selected: history,
                onSelected: (value) => _filter(() => history = value),
              ),
              FilterChip(
                label: const Text('Archived'),
                selected: archived,
                onSelected: (value) => _filter(() => archived = value),
              ),
            ],
          ),
          if (!archived)
            AppPrimaryButton('New budget', onPressed: () => _edit()),
          if (loading)
            const LinearProgressIndicator(semanticsLabel: 'Loading budgets'),
          if (error case final message?) ...[
            AppErrorMessage(message),
            TextButton(onPressed: _load, child: const Text('Try again')),
          ] else if (!loading && items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(AppSpacing.md),
              child: Text('No budgets in this view.'),
            ),
          for (final budget in items)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: InkWell(
                onTap: () => _details(budget),
                child: _BudgetCard(budget),
              ),
            ),
          if (next != null)
            TextButton(
              onPressed: loading ? null : () => _load(offset: next!),
              child: const Text('Load more'),
            ),
        ],
      ),
    ),
  );
}

class BudgetDetailPage extends StatefulWidget {
  const BudgetDetailPage(this.auth, this.repository, this.id, {super.key});
  final AuthController auth;
  final BudgetRepository repository;
  final String id;

  @override
  State<BudgetDetailPage> createState() => _BudgetDetailPageState();
}

class _BudgetDetailPageState extends State<BudgetDetailPage> {
  late Future<Budget> _result = _read();

  Future<Budget> _read() => widget.auth.authenticatedRead(
    (access) => widget.repository.get(access, widget.id),
  );

  @override
  Widget build(BuildContext context) => AuthScreenLayout(
    title: 'Budget details',
    child: FutureBuilder<Budget>(
      future: _result,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator();
        }
        if (snapshot.hasError) {
          return Column(
            children: [
              AppErrorMessage(dashboardError(snapshot.error!)),
              TextButton(
                onPressed: () => setState(() => _result = _read()),
                child: const Text('Try again'),
              ),
            ],
          );
        }
        final budget = snapshot.data!;
        return Column(
          children: [
            if (budget.archived) const ListTile(title: Text('Archived budget')),
            _BudgetCard(budget),
          ],
        );
      },
    ),
  );
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard(this.budget);
  final Budget budget;

  @override
  Widget build(BuildContext context) {
    final (status, color) = switch (budget.status) {
      'EXCEEDED' => ('Exceeded', AppColors.error),
      'LIMIT_REACHED' => ('Limit reached', AppColors.warning),
      'APPROACHING_LIMIT' => ('Approaching limit', AppColors.warning),
      _ => ('Within limit', AppColors.gold),
    };
    final progress = budget.spent > budget.amount
        ? budget.amount
        : budget.spent;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(budget.name, style: AppTypography.section),
          Text(
            '${budget.month} · $status',
            style: TextStyle(color: AppColors.forTheme(context, color)),
          ),
          FinanceAmount('Limit', budget.amount, AppColors.text),
          FinanceAmount('Spent', budget.spent, color),
          FinanceBar(progress, budget.amount, color),
          FinanceAmount('Remaining', budget.remaining, AppColors.success),
          if (budget.overspent > BigInt.zero)
            FinanceAmount('Overspent', budget.overspent, AppColors.error),
        ],
      ),
    );
  }
}

class _BudgetForm extends StatefulWidget {
  const _BudgetForm(
    this.auth,
    this.repository,
    this.categories,
    this.month,
    this.budget,
  );
  final AuthController auth;
  final BudgetRepository repository;
  final CategoryRepository categories;
  final String month;
  final Budget? budget;

  @override
  State<_BudgetForm> createState() => _BudgetFormState();
}

class _BudgetFormState extends State<_BudgetForm> {
  final form = GlobalKey<FormState>();
  late final amount = TextEditingController(
    text: widget.budget == null
        ? ''
        : walletMoney(widget.budget!.amount)
              .replaceFirst('LKR ', '')
              .replaceAll(',', ''),
  );
  late final threshold = TextEditingController(
    text: '${widget.budget?.threshold ?? 80}',
  );
  Future<List<CategoryRecord>>? options;
  String? category, error;
  var categoryScope = false;
  var busy = false;

  Future<List<CategoryRecord>> _options() async {
    final categories = <CategoryRecord>[];
    int? offset = 0;
    while (offset != null) {
      final index = offset;
      final page = await widget.auth.authenticatedRead(
        (access) => widget.categories.list(
          access,
          CategoryType.expense,
          '',
          archived: false,
          offset: index,
        ),
      );
      categories.addAll(page.items);
      offset = page.nextOffset;
    }
    return categories;
  }

  @override
  void dispose() {
    amount.dispose();
    threshold.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (busy || !form.currentState!.validate()) return;
    if (widget.budget == null && categoryScope && category == null) {
      setState(() => error = 'Select an active expense category.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.auth.authenticatedMutation(
        (access) => widget.repository.save(access, {
          'amount': amount.text.trim(),
          'warning_threshold': int.parse(threshold.text.trim()),
          if (widget.budget == null) ...{
            'month': widget.month,
            'scope': categoryScope ? 'CATEGORY' : 'OVERALL',
            if (categoryScope) 'category_id': category,
          },
        }, current: widget.budget),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) setState(() => error = dashboardError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.budget == null ? 'New budget' : 'Edit budget'),
    ),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Text(widget.budget?.month ?? widget.month),
          if (widget.budget == null)
            DropdownButtonFormField<bool>(
              initialValue: false,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Scope'),
              items: const [
                DropdownMenuItem(value: false, child: Text('Overall')),
                DropdownMenuItem(value: true, child: Text('Expense category')),
              ],
              onChanged: busy
                  ? null
                  : (value) => setState(() {
                      categoryScope = value ?? false;
                      if (categoryScope) options ??= _options();
                    }),
            )
          else
            Text(widget.budget!.name),
          if (categoryScope)
            FutureBuilder<List<CategoryRecord>>(
              future: options,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () => setState(() => options = _options()),
                    child: const Text('Retry categories'),
                  );
                }
                if (!snapshot.hasData) {
                  return const LinearProgressIndicator(
                    semanticsLabel: 'Loading categories',
                  );
                }
                return DropdownButtonFormField<String>(
                  initialValue: category,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [
                    for (final item in snapshot.data!)
                      DropdownMenuItem(value: item.id, child: Text(item.name)),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => setState(() => category = value),
                );
              },
            ),
          TextFormField(
            controller: amount,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'Limit (LKR)'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (value) {
              final text = value?.trim() ?? '';
              return validOpeningBalance(text) &&
                      text.contains(RegExp(r'[1-9]'))
                  ? null
                  : 'Enter a positive limit with up to two decimal places.';
            },
          ),
          TextFormField(
            controller: threshold,
            enabled: !busy,
            decoration: const InputDecoration(
              labelText: 'Warning threshold (%)',
            ),
            keyboardType: TextInputType.number,
            validator: (value) {
              final number = int.tryParse(value?.trim() ?? '');
              return number != null && number >= 1 && number <= 100
                  ? null
                  : 'Enter a whole percent from 1 to 100.';
            },
          ),
          const SizedBox(height: AppSpacing.md),
          if (error case final message?) AppErrorMessage(message),
          AppPrimaryButton('Save budget', busy: busy, onPressed: _save),
        ],
      ),
    ),
  );
}
