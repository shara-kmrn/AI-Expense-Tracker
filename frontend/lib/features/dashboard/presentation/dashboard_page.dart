import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../categories/presentation/category_style.dart';
import '../../incomes/data/income_repository.dart'
    show calendarDate, colomboToday;
import '../../wallets/data/wallet_repository.dart';
import '../data/dashboard_repository.dart';
import 'dashboard_controller.dart';
import 'dashboard_widgets.dart';
import 'expense_category_chart.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage(this.auth, this.repository, {super.key});
  final AuthController auth;
  final DashboardRepository repository;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> with RefreshOnReturn {
  late final controller = DashboardController(widget.auth, widget.repository);

  @override
  Future<void> reload() => controller.reload();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _selectMonth() async {
    final selected = DateTime.parse('${controller.month}-01');
    var year = selected.year;
    final today = colomboToday();
    final result = await showDialog<DateTime>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setPickerState) {
          final localizations = MaterialLocalizations.of(context);
          return AlertDialog(
            title: Row(
              children: [
                IconButton(
                  tooltip: 'Previous year',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: year > 1
                      ? () => setPickerState(() => year--)
                      : null,
                ),
                Expanded(child: Text('$year', textAlign: TextAlign.center)),
                IconButton(
                  tooltip: 'Next year',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: year < today.year
                      ? () => setPickerState(() => year++)
                      : null,
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Wrap(
                spacing: 8,
                children: [
                  for (var month = 1; month <= 12; month++)
                    TextButton(
                      onPressed: year == today.year && month > today.month
                          ? null
                          : () => Navigator.pop(context, DateTime(year, month)),
                      child: Text(
                        localizations.formatMonthYear(DateTime(year, month)),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && result != null) {
      await controller.select(calendarDate(result).substring(0, 7));
    }
  }

  @override
  Widget build(BuildContext context) => FinanceTabs(
    0,
    SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, widget.auth]),
        builder: (context, _) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Welcome, ${widget.auth.user?.fullName ?? ''}',
                      style: AppTypography.heading,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Notifications',
                    onPressed: () => context.push('/home/notifications'),
                    icon: Badge.count(
                      isLabelVisible:
                          (controller.planning.data?['unread_notifications']
                                  as int? ??
                              0) >
                          0,
                      count:
                          controller.planning.data?['unread_notifications']
                              as int? ??
                          0,
                      child: const Icon(Icons.notifications_outlined),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: AppSpacing.xs,
                children: [
                  _link(context, 'Income', '/home/income'),
                  _link(context, 'Expenses', '/home/expenses'),
                  _link(context, 'Wallet transfers', '/home/transfers'),
                  _link(context, 'Categories', '/home/categories'),
                  _link(context, 'My profile', '/home/profile'),
                ],
              ),
              TextButton.icon(
                onPressed: _selectMonth,
                icon: const Icon(Icons.calendar_month_outlined),
                label: Text(
                  MaterialLocalizations.of(
                    context,
                  ).formatMonthYear(DateTime.parse('${controller.month}-01')),
                ),
              ),
              FinanceSection(
                controller.overview,
                reload,
                (data) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Current wallet balance',
                            style: AppTypography.section,
                          ),
                          Text(
                            walletMoney(data.balance),
                            style: AppTypography.heading.copyWith(
                              color: AppColors.forTheme(
                                context,
                                AppColors.champagne,
                              ),
                            ),
                          ),
                          Text('${data.activeWallets} active wallets'),
                          if (data.reserved case final reserved?)
                            FinanceAmount(
                              'Reserved savings',
                              reserved,
                              AppColors.gold,
                            ),
                          if (data.available case final available?)
                            FinanceAmount(
                              'Available to spend',
                              available,
                              AppColors.success,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Selected-month cash flow',
                            style: AppTypography.section,
                          ),
                          FinanceAmount(
                            'Monthly income',
                            data.income,
                            AppColors.success,
                          ),
                          FinanceAmount(
                            'Monthly expenses',
                            data.expenses,
                            AppColors.error,
                          ),
                          FinanceAmount(
                            'Net cash flow',
                            data.net,
                            netColor(data.net),
                          ),
                          if (data.income == BigInt.zero &&
                              data.expenses == BigInt.zero)
                            const Text('No income or expenses this month.')
                          else ...[
                            FinanceBar(
                              data.income,
                              maxAmount(data.income, data.expenses),
                              AppColors.success,
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            FinanceBar(
                              data.expenses,
                              maxAmount(data.income, data.expenses),
                              AppColors.error,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              financeHeading('Financial management'),
              Wrap(
                spacing: AppSpacing.xs,
                children: [
                  _link(
                    context,
                    'AI Assistant',
                    '/home/assistant',
                    Icons.auto_awesome_outlined,
                  ),
                  _link(
                    context,
                    'Analytics',
                    '/home/analytics',
                    Icons.insights_outlined,
                  ),
                  _link(
                    context,
                    'Export data',
                    '/home/reports',
                    Icons.download_outlined,
                  ),
                  _link(context, 'Budgets', '/home/budgets'),
                  _link(context, 'Savings goals', '/home/savings'),
                  _link(context, 'Recurring transactions', '/home/recurring'),
                  _link(context, 'Bills', '/home/bills'),
                ],
              ),
              financeHeading('Quick actions'),
              Wrap(
                spacing: AppSpacing.xs,
                children: [
                  _link(
                    context,
                    'Add income',
                    '/home/income/add',
                    Icons.add_circle_outline,
                  ),
                  _link(
                    context,
                    'Add expense',
                    '/home/expenses/add',
                    Icons.remove_circle_outline,
                  ),
                  _link(
                    context,
                    'New transfer',
                    '/home/transfers/add',
                    Icons.swap_horiz,
                  ),
                  _link(
                    context,
                    'Manage wallets',
                    '/home/wallets',
                    Icons.account_balance_wallet_outlined,
                  ),
                ],
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Wallet overview',
                      style: AppTypography.section,
                    ),
                  ),
                  TextButton(
                    onPressed: () => context.push('/home/wallets'),
                    child: const Text('View all wallets'),
                  ),
                ],
              ),
              FinanceSection(
                controller.overview,
                reload,
                (data) => AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (data.wallets.isEmpty) ...[
                        const Text('No active wallets.'),
                        _link(context, 'Create wallet', '/home/wallets/add'),
                      ],
                      if (data.activeWallets > 0)
                        for (final type in WalletType.values)
                          FinanceAmount(
                            type.label,
                            data.breakdown
                                    .where((row) => row.type == type)
                                    .firstOrNull
                                    ?.balance ??
                                BigInt.zero,
                            AppColors.champagne,
                          ),
                      if (data.wallets.isNotEmpty) const Divider(),
                      for (final wallet in data.wallets)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CategoryBadge(
                            wallet.icon ?? 'wallet',
                            wallet.color ?? '#D4AF37',
                          ),
                          title: Text(wallet.name!),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(wallet.type.label),
                              Text(walletMoney(wallet.balance)),
                            ],
                          ),
                          onTap: () =>
                              context.push('/home/wallets/${wallet.id}'),
                        ),
                    ],
                  ),
                ),
              ),
              FinanceSection(controller.planning, reload, PlanningPreview.new),
              financeHeading('Monthly cash flow trend'),
              FinanceSection(controller.cashFlow, reload, (months) {
                final max = months.fold(
                  BigInt.zero,
                  (value, month) =>
                      maxAmount(value, maxAmount(month.income, month.expenses)),
                );
                if (max == BigInt.zero) {
                  return const Text('No cash flow in this range.');
                }
                return AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final month in months) ...[
                        financeHeading(month.month),
                        FinanceAmount(
                          'Monthly income',
                          month.income,
                          AppColors.success,
                        ),
                        FinanceBar(month.income, max, AppColors.success),
                        FinanceAmount(
                          'Monthly expenses',
                          month.expenses,
                          AppColors.error,
                        ),
                        FinanceBar(month.expenses, max, AppColors.error),
                        FinanceAmount(
                          'Net cash flow',
                          month.net,
                          netColor(month.net),
                        ),
                      ],
                    ],
                  ),
                );
              }),
              financeHeading('Expenses by category'),
              FinanceSection(
                controller.breakdown,
                reload,
                ExpenseCategoryChart.new,
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Recent transactions',
                      style: AppTypography.section,
                    ),
                  ),
                  TextButton(
                    onPressed: () => context.push('/home/activity'),
                    child: const Text('View all'),
                  ),
                ],
              ),
              FinanceSection(
                controller.overview,
                reload,
                (data) => data.recent.isEmpty
                    ? const Text('No transactions yet.')
                    : Column(
                        children: [
                          for (final item in data.recent) ActivityTile(item),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _link(
  BuildContext context,
  String label,
  String path, [
  IconData? icon,
]) => icon == null
    ? TextButton(onPressed: () => context.push(path), child: Text(label))
    : OutlinedButton.icon(
        onPressed: () => context.push(path),
        icon: Icon(icon),
        label: Text(label),
      );
