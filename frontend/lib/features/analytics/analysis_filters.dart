import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../auth/presentation/auth_controller.dart';
import '../incomes/data/income_repository.dart' show calendarDate, colomboToday;

class AnalysisFilters extends StatefulWidget {
  const AnalysisFilters(this.auth, this.onChanged, {super.key});
  final AuthController auth;
  final ValueChanged<Map<String, String>> onChanged;

  @override
  State<AnalysisFilters> createState() => _AnalysisFiltersState();
}

class _AnalysisFiltersState extends State<AnalysisFilters> {
  late Future<List<List<Map<String, dynamic>>>> _choices = _loadChoices();
  String _wallet = '', _category = '', _kind = '';

  Future<List<List<Map<String, dynamic>>>> _loadChoices() async {
    Future<List<Map<String, dynamic>>> all(
      Endpoint endpoint,
      bool active,
    ) async {
      final items = <Map<String, dynamic>>[];
      int? offset = 0;
      while (offset != null && mounted) {
        final data = await widget.auth.authenticatedRead(
          (token) => widget.auth.repository.client.send(
            endpoint,
            bearer: token,
            query: {'limit': '100', 'offset': '$offset', 'active': '$active'},
          ),
        );
        items.addAll((data['items'] as List).cast<Map<String, dynamic>>());
        offset = data['next_offset'] as int?;
      }
      items.sort(
        (a, b) => (a['name'] as String).compareTo(b['name'] as String),
      );
      return items;
    }

    final lists = await Future.wait([
      for (final endpoint in [Endpoint.wallets, Endpoint.categories])
        for (final active in [true, false]) all(endpoint, active),
    ]);
    return [
      [...lists[0], ...lists[1]],
      [...lists[2], ...lists[3]],
    ];
  }

  void _emit() => widget.onChanged({
    if (_wallet.isNotEmpty) 'wallet_id': _wallet,
    if (_category.isNotEmpty) 'category_id': _category,
    if (_kind.isNotEmpty) 'transaction_type': _kind,
  });

  Widget _selector(
    String label,
    String value,
    Map<String, String> options,
    ValueChanged<String> change,
  ) => DropdownButtonFormField<String>(
    key: ValueKey((label, value)),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final option in options.entries)
        DropdownMenuItem(
          value: option.key,
          child: Text(option.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (next) {
      if (next == null) return;
      setState(() => change(next));
      _emit();
    },
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _selector(
        'Transaction type',
        _kind,
        const {'': 'All cash flow', 'INCOME': 'Income', 'EXPENSE': 'Expenses'},
        (value) {
          _kind = value;
          _category = '';
        },
      ),
      const SizedBox(height: 8),
      FutureBuilder<List<List<Map<String, dynamic>>>>(
        future: _choices,
        builder: (context, state) {
          if (state.hasError) {
            return TextButton(
              onPressed: () => setState(() => _choices = _loadChoices()),
              child: const Text('Retry loading wallets and categories'),
            );
          }
          if (!state.hasData) return const LinearProgressIndicator();
          final [wallets, categories] = state.data!;
          String name(Map<String, dynamic> item) =>
              '${item['name']}${item['is_active'] == false ? ' (archived)' : ''}';
          return Column(
            children: [
              _selector('Wallet', _wallet, {
                '': 'All wallets',
                for (final wallet in wallets)
                  wallet['id'] as String: name(wallet),
              }, (value) => _wallet = value),
              const SizedBox(height: 8),
              _selector('Category', _category, {
                '': 'All categories',
                for (final category in categories)
                  if (_kind.isEmpty || category['type'] == _kind)
                    category['id'] as String: name(category),
              }, (value) => _category = value),
            ],
          );
        },
      ),
    ],
  );
}

DateTimeRange initialAnalysisRange() {
  final today = colomboToday();
  return DateTimeRange(start: DateTime(today.year, today.month), end: today);
}

Future<DateTimeRange?> pickAnalysisRange(
  BuildContext context,
  DateTimeRange range,
) => showDateRangePicker(
  context: context,
  firstDate: DateTime(1900),
  lastDate: colomboToday(),
  initialDateRange: range,
);

Map<String, String> rangeQuery(DateTimeRange range) => {
  'start_date': calendarDate(range.start),
  'end_date': calendarDate(range.end),
};
