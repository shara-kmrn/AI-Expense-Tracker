import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../auth/presentation/auth_controller.dart';
import '../dashboard/data/dashboard_repository.dart';
import '../dashboard/presentation/dashboard_widgets.dart';
import '../incomes/data/income_repository.dart' show calendarDate, colomboToday;
import 'analysis_filters.dart';

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage(this.auth, {super.key});
  final AuthController auth;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class CashTotals {
  CashTotals(Map<String, dynamic> data)
    : income = dashboardMoney(data['income']),
      expenses = dashboardMoney(data['expenses']),
      net = dashboardMoney(data['net_cash_flow']);

  final BigInt income, expenses, net;
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  String _period = 'month', _granularity = 'day';
  late DateTime _anchor = colomboToday();
  DateTimeRange _range = initialAnalysisRange();
  Map<String, String> _filters = const {};
  Map<String, dynamic>? _data;
  String? _error;
  int _generation = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final query = {
      'period': _period,
      'granularity': _granularity,
      ..._filters,
      if (_period == 'custom')
        ...rangeQuery(_range)
      else
        'start_date': calendarDate(_anchor),
    };
    setState(() {
      _loading = true;
      _data = null;
      _error = null;
    });
    try {
      final data = await widget.auth.authenticatedRead(
        (token) => widget.auth.repository.client.send(
          Endpoint.analytics,
          bearer: token,
          query: query,
        ),
      );
      if (mounted && generation == _generation) _data = data;
    } catch (error) {
      if (mounted && generation == _generation) {
        _error = error is ApiFailure
            ? error.message
            : 'Could not load analytics.';
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _pickDates() async {
    if (_period == 'custom') {
      final result = await pickAnalysisRange(context, _range);
      if (result == null || !mounted) return;
      _range = result;
    } else {
      final result = await showDatePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: colomboToday(),
        initialDate: _anchor,
      );
      if (result == null || !mounted) return;
      _anchor = result;
    }
    await _load();
  }

  Widget _flow(CashTotals totals, {BigInt? scale}) {
    final scheme = Theme.of(context).colorScheme;
    final maximum = scale ?? maxAmount(totals.income, totals.expenses);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinanceAmount('Income', totals.income, scheme.primary),
        if (maximum > BigInt.zero)
          FinanceBar(totals.income, maximum, scheme.primary),
        FinanceAmount('Expenses', totals.expenses, scheme.error),
        if (maximum > BigInt.zero)
          FinanceBar(totals.expenses, maximum, scheme.error),
        FinanceAmount('Net cash flow', totals.net, scheme.onSurface),
      ],
    );
  }

  List<Widget> _results(Map<String, dynamic> data) {
    final totals = CashTotals(data['totals'] as Map<String, dynamic>);
    final previous = CashTotals(
      data['previous_totals'] as Map<String, dynamic>,
    );
    final trends = (data['trend'] as List).cast<Map<String, dynamic>>();
    final buckets = trends
        .map((row) => (row['bucket'] as String, CashTotals(row)))
        .toList();
    final trendScale = buckets.fold(
      BigInt.zero,
      (max, bucket) =>
          maxAmount(max, maxAmount(bucket.$2.income, bucket.$2.expenses)),
    );
    final categories = (data['category_breakdown'] as List)
        .cast<Map<String, dynamic>>();
    final wallets = (data['wallet_breakdown'] as List)
        .cast<Map<String, dynamic>>();
    final comparison = data['comparison'] as Map<String, dynamic>;
    final planning = data['planning'] as Map<String, dynamic>?;
    return [
      Text('${data['start_date']} to ${data['end_date']} · LKR'),
      _flow(totals),
      if (totals.income == BigInt.zero && totals.expenses == BigInt.zero)
        const Text('No recorded cash flow matches these filters.'),
      ExpansionTile(
        title: const Text('Previous period'),
        children: [
          if (data['previous_end_date'] != null)
            Text(
              '${data['previous_start_date']} to ${data['previous_end_date']}',
            ),
          _flow(previous),
          for (final entry in const {
            'income': 'Income',
            'expenses': 'Expenses',
            'net_cash_flow': 'Net cash flow',
          }.entries)
            ListTile(
              title: Text('${entry.value} change'),
              subtitle: Text(
                '${signedMoney(dashboardMoney(comparison[entry.key]['difference']))} · '
                '${comparison[entry.key]['percent_change'] == null ? 'Percentage unavailable' : "${comparison[entry.key]['percent_change']}%"}',
              ),
            ),
        ],
      ),
      ExpansionTile(
        title: const Text('Cash-flow trends'),
        children: [
          if (totals.income == BigInt.zero && totals.expenses == BigInt.zero)
            const Text('No activity in this period.'),
          for (final (bucket, amounts) in buckets)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(bucket),
                  _flow(amounts, scale: trendScale),
                ],
              ),
            ),
        ],
      ),
      for (final kind in ['EXPENSE', 'INCOME'])
        ExpansionTile(
          title: Text(
            kind == 'EXPENSE'
                ? 'Top spending categories'
                : 'Income by category',
          ),
          children: [
            if (!categories.any((row) => row['type'] == kind))
              const Text('No categories in this period.'),
            for (final row in categories.where((row) => row['type'] == kind))
              ListTile(
                title: Text(row['name'] as String),
                subtitle: Text(
                  '${signedMoney(dashboardMoney(row['amount']))} · ${row['share_percent']}%',
                ),
              ),
          ],
        ),
      ExpansionTile(
        title: const Text('Wallet breakdown'),
        children: [
          if (wallets.isEmpty) const Text('No wallet activity in this period.'),
          for (final row in wallets)
            ListTile(
              title: Text(row['name'] as String),
              subtitle: Text(
                '${row['type']} · ${signedMoney(dashboardMoney(row['amount']))}',
              ),
            ),
        ],
      ),
      if (planning != null) ..._planning(planning),
      Wrap(
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => context.push('/home/budgets'),
            child: const Text('All budgets'),
          ),
          TextButton(
            onPressed: () => context.push('/home/savings'),
            child: const Text('All savings goals'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _planning(Map<String, dynamic> planning) {
    final budget = planning['budget'] as Map<String, dynamic>;
    final overall = budget['overall'] as Map<String, dynamic>?;
    final categories = (planning['category_budgets'] as List)
        .cast<Map<String, dynamic>>();
    final goals = (planning['savings'] as List).cast<Map<String, dynamic>>();
    String amount(Object? value) => signedMoney(dashboardMoney(value));
    return [
      ExpansionTile(
        title: Text("Budget performance · ${budget['month']}"),
        children: [
          ListTile(
            title: const Text('Overall budget'),
            subtitle: Text(
              overall == null
                  ? 'No overall budget.'
                  : "${amount(overall['spent'])} used of ${amount(overall['amount'])}",
            ),
          ),
          for (final item in categories)
            ListTile(
              title: Text(item['category']['name'] as String),
              subtitle: Text(
                "${amount(item['spent'])} used of ${amount(item['amount'])}",
              ),
            ),
        ],
      ),
      ExpansionTile(
        title: const Text('Current savings progress'),
        children: [
          if (goals.isEmpty)
            const ListTile(title: Text('No active savings goals.')),
          for (final goal in goals)
            ListTile(
              title: Text(goal['name'] as String),
              subtitle: Text(
                "${amount(goal['allocated'])} reserved of ${amount(goal['target'])}",
              ),
              onTap: () => context.push("/home/savings/${goal['id']}"),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Analytics'),
      actions: [
        IconButton(
          tooltip: 'Export report',
          icon: const Icon(Icons.download),
          onPressed: () => context.push('/home/reports'),
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final period in const {
                'day': 'Daily',
                'week': 'Weekly',
                'month': 'Monthly',
                'custom': 'Custom',
              }.entries)
                ChoiceChip(
                  label: Text(period.value),
                  selected: _period == period.key,
                  onSelected: (_) {
                    _period = period.key;
                    _load();
                  },
                ),
            ],
          ),
          TextButton.icon(
            onPressed: _pickDates,
            icon: const Icon(Icons.calendar_month),
            label: Text(
              _period == 'custom'
                  ? '${calendarDate(_range.start)} to ${calendarDate(_range.end)}'
                  : 'Period containing ${calendarDate(_anchor)}',
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: _granularity,
            decoration: const InputDecoration(labelText: 'Trend intervals'),
            items: const [
              DropdownMenuItem(value: 'day', child: Text('Daily')),
              DropdownMenuItem(value: 'week', child: Text('Weekly')),
              DropdownMenuItem(value: 'month', child: Text('Monthly')),
            ],
            onChanged: (value) {
              if (value != null) {
                _granularity = value;
                _load();
              }
            },
          ),
          const SizedBox(height: 8),
          AnalysisFilters(widget.auth, (value) {
            _filters = value;
            _load();
          }),
          const SizedBox(height: 16),
          if (_loading) const LinearProgressIndicator(),
          if (_error case final error?) ...[
            Text(error),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ],
          if (_data case final data?) ..._results(data),
        ],
      ),
    ),
  );
}
