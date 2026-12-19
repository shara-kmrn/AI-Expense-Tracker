import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../incomes/data/income_repository.dart' show calendarDate;
import '../../wallets/data/wallet_repository.dart';
import '../data/dashboard_repository.dart';
import 'dashboard_controller.dart';

mixin RefreshOnReturn<T extends StatefulWidget> on State<T> {
  bool _visible = false;
  Future<void> reload();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.isCurrentOf(context) ?? true;
    if (visible && !_visible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _visible) reload();
      });
    }
    _visible = visible;
  }
}

class FinanceTabs extends StatelessWidget {
  const FinanceTabs(this.selected, this.child, {super.key});
  final int selected;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: NavigationBar(
      selectedIndex: selected,
      onDestinationSelected: (index) {
        if (index != selected) {
          context.go(
            const [
              '/home',
              '/home/wallets',
              '/home/activity',
              '/home/settings',
            ][index],
          );
        }
      },
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
        NavigationDestination(
          icon: Icon(Icons.account_balance_wallet_outlined),
          label: 'Wallets',
        ),
        NavigationDestination(
          icon: Icon(Icons.receipt_long_outlined),
          label: 'Activity',
        ),
        NavigationDestination(
          icon: Icon(Icons.settings_outlined),
          label: 'Settings',
        ),
      ],
    ),
  );
}

Widget financeHeading(String label) => Padding(
  padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.xs),
  child: Text(label, style: AppTypography.section),
);

class FinanceSection<T> extends StatelessWidget {
  const FinanceSection(this.section, this.retry, this.content, {super.key});
  final DashboardSection<T> section;
  final Future<void> Function() retry;
  final Widget Function(T) content;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (section.data != null) content(section.data as T),
      if (section.loading)
        const LinearProgressIndicator(semanticsLabel: 'Loading financial data'),
      if (section.error case final error?) ...[
        AppErrorMessage(
          section.data == null
              ? error
              : 'Refresh failed. Showing previous data. $error',
        ),
        TextButton(onPressed: retry, child: const Text('Try again')),
      ],
    ],
  );
}

class FinanceAmount extends StatelessWidget {
  const FinanceAmount(this.label, this.amount, this.color, {super.key});
  final String label;
  final BigInt amount;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Wrap(
      spacing: 8,
      children: [
        Text(label),
        Text(
          signedMoney(amount),
          style: TextStyle(
            color: AppColors.forTheme(context, color),
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class PlanningPreview extends StatelessWidget {
  const PlanningPreview(this.data, {super.key});
  final Map<String, dynamic> data;

  List<Map<String, dynamic>> _items(String key) =>
      (data[key] as List).cast<Map<String, dynamic>>();

  @override
  Widget build(BuildContext context) {
    final overall =
        (data['budget'] as Map<String, dynamic>)['overall']
            as Map<String, dynamic>?;
    final bills = data['bills'] as Map<String, dynamic>;
    String money(Object? amount) => signedMoney(dashboardMoney(amount));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: const Text('Overall budget'),
          subtitle: Text(
            overall == null
                ? 'No overall budget for this month.'
                : "${money(overall['spent'])} of ${money(overall['amount'])} · ${overall['utilization_percent']}%",
          ),
          onTap: () => context.push('/home/budgets'),
        ),
        for (final alert in _items('budget_warnings'))
          ListTile(
            leading: const Icon(Icons.warning_amber),
            title: Text(
              (alert['category'] as Map<String, dynamic>?)?['name']
                      as String? ??
                  'Category budget',
            ),
            subtitle: Text(
              "${alert['utilization_percent']}% used · ${(alert['status'] as String).replaceAll('_', ' ').toLowerCase()}",
            ),
            onTap: () => context.push('/home/budgets'),
          ),
        ExpansionTile(
          title: const Text('Savings goals'),
          children: [
            if (_items('savings').isEmpty)
              const ListTile(title: Text('No active savings goals.')),
            for (final goal in _items('savings'))
              ListTile(
                title: Text(goal['name'] as String),
                subtitle: Text(
                  "${money(goal['allocated'])} reserved of ${money(goal['target'])}",
                ),
                onTap: () => context.push("/home/savings/${goal['id']}"),
              ),
          ],
        ),
        ExpansionTile(
          title: const Text('Bills'),
          subtitle: Text(
            "${bills['upcoming']} upcoming · ${bills['due_today']} due today · ${bills['overdue']} overdue",
          ),
          children: [
            for (final stage in const {
              'due_bills': 'Due today',
              'overdue_bills': 'Overdue',
              'upcoming_bills': 'Upcoming',
            }.entries)
              for (final bill in _items(stage.key))
                ListTile(
                  title: Text(bill['title'] as String),
                  subtitle: Text(
                    "${stage.value} · ${bill['due_date']} · ${money(bill['amount'])}",
                  ),
                  onTap: () => context.push("/home/bills/${bill['id']}"),
                ),
          ],
        ),
        ExpansionTile(
          title: const Text('Recurring transactions due'),
          children: [
            if (_items('due_recurring').isEmpty)
              const ListTile(title: Text('No recurring transactions due.')),
            for (final schedule in _items('due_recurring'))
              ListTile(
                title: Text(schedule['title'] as String),
                subtitle: Text(
                  "${schedule['next_date']} · ${money(schedule['amount'])}",
                ),
                onTap: () => context.push("/home/recurring/${schedule['id']}"),
              ),
          ],
        ),
      ],
    );
  }
}

BigInt maxAmount(BigInt a, BigInt b) => a > b ? a : b;

class FinanceBar extends StatelessWidget {
  const FinanceBar(this.amount, this.total, this.color, {super.key});
  final BigInt amount, total;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LinearProgressIndicator(
      value: total == BigInt.zero
          ? 0
          : ((amount * BigInt.from(10000)) ~/ total).toInt() / 10000,
      minHeight: 7,
      color: AppColors.forTheme(context, color),
      backgroundColor: AppColors.forTheme(context, AppColors.elevated),
      borderRadius: BorderRadius.circular(8),
    ),
  );
}

class ActivityTile extends StatelessWidget {
  const ActivityTile(this.item, {super.key});
  final ActivityEntry item;

  @override
  Widget build(BuildContext context) {
    final (icon, color, sign) = switch (item.kind) {
      ActivityKind.income => (Icons.south_west, AppColors.success, '+'),
      ActivityKind.expense => (Icons.north_east, AppColors.error, '−'),
      ActivityKind.transfer => (Icons.swap_horiz, AppColors.champagne, ''),
      ActivityKind.reversal => (Icons.undo, AppColors.champagne, ''),
    };
    final foreground = AppColors.forTheme(context, color);
    return Card(
      child: ListTile(
        key: ValueKey(item.identity),
        leading: Icon(icon, color: foreground),
        title: Text(item.title),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                item.kind.label,
                calendarDate(item.date),
                ?item.category,
                ?item.wallet,
                if (item.source != null) '${item.source} → ${item.destination}',
                if (item.status == 'reversed') 'Reversed',
              ].join(' · '),
            ),
            Text(
              '$sign${walletMoney(item.amount)}',
              style: TextStyle(color: foreground),
            ),
          ],
        ),
        onTap: () => context.push(item.route),
      ),
    );
  }
}

Color netColor(BigInt amount) => switch (amount.sign) {
  -1 => AppColors.error,
  1 => AppColors.success,
  _ => AppColors.text,
};
