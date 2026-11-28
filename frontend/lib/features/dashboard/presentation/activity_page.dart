import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../incomes/data/income_repository.dart'
    show calendarDate, colomboToday;
import '../../transfers/data/transfer_repository.dart';
import '../../wallets/data/wallet_repository.dart';
import '../data/dashboard_repository.dart';
import 'dashboard_controller.dart';
import 'dashboard_widgets.dart';

class UnifiedActivityPage extends StatefulWidget {
  const UnifiedActivityPage(
    this.auth,
    this.repository,
    this.transfers, {
    super.key,
  });
  final AuthController auth;
  final DashboardRepository repository;
  final TransferRepository transfers;

  @override
  State<UnifiedActivityPage> createState() => _UnifiedActivityPageState();
}

class _UnifiedActivityPageState extends State<UnifiedActivityPage>
    with RefreshOnReturn {
  late final controller = ActivityController(widget.auth, widget.repository);
  final _search = TextEditingController();
  Future<List<WalletRecord>>? _wallets;

  @override
  Future<void> reload() {
    _wallets ??= _loadWallets();
    return controller.reload();
  }

  Future<List<WalletRecord>> _loadWallets() =>
      widget.transfers.walletOptions(widget.auth, archived: true);

  @override
  void dispose() {
    _search.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> _dates() async {
    final filters = controller.filters;
    final current = filters.dates;
    final dates = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1),
      lastDate: colomboToday(),
      initialDateRange: current == null
          ? null
          : DateTimeRange(start: current.start, end: current.end),
    );
    if (!mounted || dates == null) return;
    controller.apply((
      kind: filters.kind,
      wallet: filters.wallet,
      search: filters.search,
      dates: (start: dates.start, end: dates.end),
    ));
  }

  @override
  Widget build(BuildContext context) => FinanceTabs(
    2,
    Scaffold(
      appBar: AppBar(title: const Text('Transaction history')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final filters = controller.filters;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                TextField(
                  controller: _search,
                  maxLength: 120,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Search transactions',
                    suffixIcon: IconButton(
                      tooltip: 'Search',
                      icon: const Icon(Icons.search),
                      onPressed: () => _submitSearch(_search.text),
                    ),
                  ),
                  onSubmitted: _submitSearch,
                ),
                DropdownButtonFormField<ActivityKind>(
                  key: ValueKey(filters.kind),
                  initialValue: filters.kind,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Transaction type',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All types'),
                    ),
                    for (final kind in ActivityKind.values)
                      DropdownMenuItem(value: kind, child: Text(kind.label)),
                  ],
                  onChanged: (kind) => controller.apply((
                    kind: kind,
                    wallet: filters.wallet,
                    search: filters.search,
                    dates: filters.dates,
                  )),
                ),
                const SizedBox(height: AppSpacing.xs),
                FutureBuilder<List<WalletRecord>>(
                  future: _wallets,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return TextButton(
                        onPressed: () =>
                            setState(() => _wallets = _loadWallets()),
                        child: const Text('Retry wallet filters'),
                      );
                    }
                    return DropdownButtonFormField<String>(
                      key: ValueKey(filters.wallet),
                      initialValue: filters.wallet,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Wallet'),
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('All wallets'),
                        ),
                        for (final wallet
                            in snapshot.data ?? const <WalletRecord>[])
                          DropdownMenuItem(
                            value: wallet.id,
                            child: Text(
                              wallet.active
                                  ? wallet.name
                                  : '${wallet.name} (archived)',
                            ),
                          ),
                      ],
                      onChanged: snapshot.hasData
                          ? (wallet) => controller.apply((
                              kind: filters.kind,
                              wallet: wallet,
                              search: filters.search,
                              dates: filters.dates,
                            ))
                          : null,
                    );
                  },
                ),
                Wrap(
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.date_range),
                      onPressed: _dates,
                      label: Text(
                        filters.dates == null
                            ? 'Date range'
                            : '${calendarDate(filters.dates!.start)} – ${calendarDate(filters.dates!.end)}',
                      ),
                    ),
                    if (filters != emptyActivityFilters)
                      TextButton(
                        onPressed: () {
                          _search.clear();
                          controller.apply(emptyActivityFilters);
                        },
                        child: const Text('Clear filters'),
                      ),
                  ],
                ),
                if (controller.loading)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Loading transactions',
                  ),
                if (controller.error case final error?) ...[
                  AppErrorMessage(
                    controller.loaded
                        ? 'Showing previous results. $error'
                        : error,
                  ),
                  TextButton(
                    onPressed: controller.reload,
                    child: const Text('Try again'),
                  ),
                ] else if (controller.loaded && controller.items.isEmpty)
                  const Text('No transactions match.'),
                for (final transaction in controller.items)
                  ActivityTile(transaction),
                if (controller.next != null)
                  OutlinedButton(
                    onPressed: controller.loading ? null : controller.more,
                    child: const Text('Load more'),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );

  void _submitSearch(String text) {
    final filters = controller.filters;
    controller.apply((
      kind: filters.kind,
      wallet: filters.wallet,
      search: text.trim(),
      dates: filters.dates,
    ));
  }
}
