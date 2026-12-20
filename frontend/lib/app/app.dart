import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/widgets/app_widgets.dart';
import '../features/analytics/analytics_page.dart';
import '../features/assistant/assistant_page.dart';
import '../features/auth/presentation/auth_controller.dart';
import '../features/auth/presentation/auth_forms.dart';
import '../features/budgets/data/budget_repository.dart';
import '../features/budgets/presentation/budgets_page.dart';
import '../features/bills/data/bill_repository.dart';
import '../features/bills/presentation/bills_page.dart';
import '../features/recurring/data/recurring_repository.dart';
import '../features/recurring/presentation/recurring_page.dart';
import '../features/savings/data/savings_repository.dart';
import '../features/savings/presentation/savings_pages.dart';
import '../features/categories/data/category_repository.dart';
import '../features/categories/presentation/categories_page.dart';
import '../features/categories/presentation/category_form.dart';
import '../features/dashboard/data/dashboard_repository.dart';
import '../features/dashboard/presentation/activity_page.dart';
import '../features/dashboard/presentation/dashboard_page.dart';
import '../features/dashboard/presentation/dashboard_widgets.dart';
import '../features/profile/presentation/account_pages.dart';
import '../features/notifications/notifications_page.dart';
import '../features/reports/reports_page.dart';
import '../features/settings/settings_controller.dart';
import '../features/incomes/data/income_repository.dart';
import '../features/incomes/data/income_choices.dart';
import '../features/incomes/presentation/income_form.dart';
import '../features/incomes/presentation/income_pages.dart';
import '../features/transfers/data/transfer_repository.dart';
import '../features/transfers/presentation/transfer_form.dart';
import '../features/transfers/presentation/transfer_pages.dart';
import '../features/wallets/data/wallet_repository.dart';
import '../features/wallets/presentation/wallet_form.dart';
import '../features/wallets/presentation/wallet_pages.dart';
import 'theme.dart';

class ExpenseTrackerApp extends StatefulWidget {
  const ExpenseTrackerApp({
    required this.auth,
    this.canDelete = kDebugMode,
    super.key,
  });
  final AuthController auth;
  final bool canDelete;

  @override
  State<ExpenseTrackerApp> createState() => _ExpenseTrackerAppState();
}

class _ExpenseTrackerAppState extends State<ExpenseTrackerApp> {
  late final GoRouter _router;
  late final SettingsController _settings;
  late final IncomeRepository _incomes;
  late final IncomeRepository _expenses;
  late final TransferRepository _transfers;
  late final SavingsRepository _savings;
  late final RecurringRepository _recurring;
  late final BillRepository _bills;
  String? _incomeOwner;

  void _clearIncomeOnAccountChange() {
    final owner = widget.auth.user?.id;
    if (owner != _incomeOwner) {
      _incomes.pending = null;
      _expenses.pending = null;
      _transfers.clearPending();
      _savings.pending = null;
      _recurring.pending = null;
      _bills.pending = null;
    }
    _incomeOwner = owner;
  }

  @override
  void initState() {
    super.initState();
    final auth = widget.auth;
    _settings = SettingsController(auth);
    final categories = CategoryRepository(auth.repository.client);
    final budgets = BudgetRepository(auth.repository.client);
    final savings = _savings = SavingsRepository(auth.repository.client);
    final recurring = _recurring = RecurringRepository(auth.repository.client);
    final bills = _bills = BillRepository(auth.repository.client);
    final dashboard = DashboardRepository(auth.repository.client);
    final wallets = WalletRepository(auth.repository.client);
    final transfers = _transfers = TransferRepository(
      auth.repository.client,
      wallets,
    );
    final incomes = _incomes = IncomeRepository(auth.repository.client);
    final expenses = _expenses = IncomeRepository(
      auth.repository.client,
      expense: true,
    );
    _incomeOwner = auth.user?.id;
    auth.addListener(_clearIncomeOnAccountChange);
    final incomeChoices = IncomeChoiceLoader(categories, wallets);
    final expenseChoices = IncomeChoiceLoader(
      categories,
      wallets,
      categoryType: CategoryType.expense,
    );
    GoRoute form(String path, FormAction action) => GoRoute(
      path: path,
      builder: (_, _) => ListenableBuilder(
        listenable: auth,
        builder: (_, _) => AccountForm(action, auth),
      ),
    );
    GoRoute financialRoute(
      String path,
      IncomeRepository repository,
      IncomeChoiceLoader choices,
    ) => GoRoute(
      path: path,
      builder: (_, _) => IncomeHistory(
        auth,
        repository,
        choices,
        key: ValueKey(auth.user?.id),
      ),
      routes: [
        GoRoute(
          path: 'add',
          builder: (_, _) => IncomeEditor(
            auth,
            repository,
            choices,
            key: ValueKey(auth.user?.id),
          ),
        ),
        GoRoute(
          path: ':id',
          builder: (_, state) => IncomeDetails(
            auth,
            repository,
            state.pathParameters['id']!,
            key: ValueKey((auth.user?.id, state.pathParameters['id'])),
          ),
          routes: [
            GoRoute(
              path: 'edit',
              builder: (_, state) => IncomeEditor(
                auth,
                repository,
                choices,
                id: state.pathParameters['id'],
                key: ValueKey((auth.user?.id, state.pathParameters['id'])),
              ),
            ),
          ],
        ),
      ],
    );
    _router = GoRouter(
      refreshListenable: auth,
      redirect: (_, state) {
        final path = state.uri.path;
        final private = path == '/home' || path.startsWith('/home/');
        if (auth.stage == AuthStage.starting ||
            auth.stage == AuthStage.retryStartup) {
          return path == '/' ? null : '/';
        }
        if (auth.stage == AuthStage.signedOut && (path == '/' || private)) {
          return '/login';
        }
        if (auth.stage == AuthStage.signedIn && !private) return '/home';
        if (!widget.canDelete && path == '/home/settings/delete') {
          return '/home/settings';
        }
        return null;
      },
      routes: [
        GoRoute(path: '/', builder: (_, _) => _Splash(auth)),
        form('/login', FormAction.login),
        form('/register', FormAction.register),
        form('/forgot', FormAction.forgot),
        form('/reset', FormAction.reset),
        GoRoute(
          path: '/home',
          builder: (_, _) =>
              DashboardPage(auth, dashboard, key: ValueKey(auth.user?.id)),
          routes: [
            GoRoute(
              path: 'assistant',
              builder: (_, _) =>
                  AssistantPage(auth, key: ValueKey(auth.user?.id)),
            ),
            GoRoute(
              path: 'analytics',
              builder: (_, _) =>
                  AnalyticsPage(auth, key: ValueKey(auth.user?.id)),
            ),
            GoRoute(
              path: 'notifications',
              builder: (_, _) =>
                  NotificationsPage(auth, key: ValueKey(auth.user?.id)),
            ),
            GoRoute(
              path: 'reports',
              builder: (_, _) =>
                  ReportsPage(auth, key: ValueKey(auth.user?.id)),
            ),
            GoRoute(
              path: 'activity',
              builder: (_, _) => UnifiedActivityPage(
                auth,
                dashboard,
                transfers,
                key: ValueKey(auth.user?.id),
              ),
            ),
            GoRoute(
              path: 'budgets',
              builder: (_, _) => BudgetsPage(
                auth,
                budgets,
                categories,
                key: ValueKey(auth.user?.id),
              ),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (_, state) => BudgetDetailPage(
                    auth,
                    budgets,
                    state.pathParameters['id']!,
                    key: ValueKey((auth.user?.id, state.pathParameters['id'])),
                  ),
                ),
              ],
            ),
            GoRoute(
              path: 'profile',
              builder: (_, _) => ProfilePage(auth),
              routes: [form('edit', FormAction.edit)],
            ),
            GoRoute(
              path: 'savings',
              builder: (_, _) => SavingsPage(
                auth,
                savings,
                transfers,
                key: ValueKey(auth.user?.id),
              ),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (_, state) {
                    final id = state.pathParameters['id']!;
                    return SavingsPage(
                      auth,
                      savings,
                      transfers,
                      id: id,
                      key: ValueKey((auth.user?.id, id)),
                    );
                  },
                ),
              ],
            ),
            GoRoute(
              path: 'recurring',
              builder: (_, _) => RecurringPage(
                auth,
                recurring,
                incomeChoices,
                expenseChoices,
                key: ValueKey(auth.user?.id),
              ),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (_, state) {
                    final id = state.pathParameters['id']!;
                    return RecurringPage(
                      auth,
                      recurring,
                      incomeChoices,
                      expenseChoices,
                      id: id,
                      key: ValueKey((auth.user?.id, id)),
                    );
                  },
                ),
              ],
            ),
            GoRoute(
              path: 'bills',
              builder: (_, _) => BillsPage(
                auth,
                bills,
                expenseChoices,
                key: ValueKey(auth.user?.id),
              ),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (_, state) {
                    final id = state.pathParameters['id']!;
                    return BillsPage(
                      auth,
                      bills,
                      expenseChoices,
                      id: id,
                      key: ValueKey((auth.user?.id, id)),
                    );
                  },
                ),
              ],
            ),
            GoRoute(
              path: 'settings',
              builder: (_, _) => FinanceTabs(
                3,
                SettingsPage(
                  auth,
                  canDelete: widget.canDelete,
                  settings: _settings,
                ),
              ),
              routes: [
                form('password', FormAction.change),
                form('delete', FormAction.delete),
              ],
            ),
            financialRoute('income', incomes, incomeChoices),
            financialRoute('expenses', expenses, expenseChoices),
            GoRoute(
              path: 'transfers',
              builder: (_, _) => TransferHistoryPage(
                auth,
                transfers,
                key: ValueKey(auth.user?.id),
              ),
              routes: [
                GoRoute(
                  path: 'add',
                  builder: (_, _) => TransferEditor(
                    auth,
                    transfers,
                    key: ValueKey(auth.user?.id),
                  ),
                ),
                GoRoute(
                  path: ':id',
                  builder: (_, state) => TransferDetailsPage(
                    auth,
                    transfers,
                    state.pathParameters['id']!,
                    key: ValueKey((auth.user?.id, state.pathParameters['id'])),
                  ),
                  routes: [
                    GoRoute(
                      path: 'reverse',
                      builder: (_, state) => TransferEditor(
                        auth,
                        transfers,
                        originalId: state.pathParameters['id']!,
                        key: ValueKey((
                          auth.user?.id,
                          state.pathParameters['id'],
                        )),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            GoRoute(
              path: 'wallets',
              builder: (_, _) => FinanceTabs(
                1,
                WalletsPage(auth, wallets, key: ValueKey(auth.user?.id)),
              ),
              routes: [
                GoRoute(
                  path: 'add',
                  builder: (_, _) =>
                      WalletForm(auth, wallets, key: ValueKey(auth.user?.id)),
                ),
                GoRoute(
                  path: ':id',
                  builder: (_, state) => WalletDetailsPage(
                    auth,
                    wallets,
                    state.pathParameters['id']!,
                    key: ValueKey((auth.user?.id, state.pathParameters['id'])),
                  ),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (_, state) => EditWalletPage(
                        auth,
                        wallets,
                        state.pathParameters['id']!,
                        key: ValueKey((
                          auth.user?.id,
                          state.pathParameters['id'],
                        )),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            GoRoute(
              path: 'categories',
              builder: (_, _) => CategoriesPage(auth, categories),
              routes: [
                GoRoute(
                  path: 'add',
                  builder: (_, state) => CategoryForm(
                    auth,
                    categories,
                    state.uri.queryParameters['type'] ==
                            CategoryType.income.code
                        ? CategoryType.income
                        : CategoryType.expense,
                  ),
                ),
                GoRoute(
                  path: ':id/edit',
                  builder: (_, state) => EditCategoryPage(
                    auth,
                    categories,
                    state.pathParameters['id']!,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
      errorBuilder: (context, _) => AuthScreenLayout(
        child: AppSecondaryButton(
          'Return to the app',
          onPressed: () => context.go('/'),
        ),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) auth.initialize();
    });
  }

  @override
  void dispose() {
    widget.auth.removeListener(_clearIncomeOnAccountChange);
    _settings.dispose();
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _settings,
    builder: (_, _) => MaterialApp.router(
      title: 'AI Expense Tracker',
      theme: lightTheme(),
      darkTheme: darkTheme(),
      themeMode: _settings.preferences?.theme ?? ThemeMode.dark,
      debugShowCheckedModeBanner: false,
      routerConfig: _router,
    ),
  );
}

class _Splash extends StatelessWidget {
  const _Splash(this.auth);
  final AuthController auth;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: auth,
    builder: (context, _) => AuthScreenLayout(
      midnight: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AppLogo(),
          const SizedBox(height: AppSpacing.lg),
          if (auth.stage == AuthStage.retryStartup) ...[
            AppErrorMessage(auth.notice ?? 'Could not restore your session.'),
            const SizedBox(height: AppSpacing.md),
            AppPrimaryButton('Try again', onPressed: auth.initialize),
            const SizedBox(height: AppSpacing.sm),
            AppSecondaryButton('Go to sign in', onPressed: auth.logout),
          ] else
            const AppLoadingIndicator(),
        ],
      ),
    ),
  );
}
