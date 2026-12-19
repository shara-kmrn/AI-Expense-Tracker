import '../../../core/network/api_client.dart';
import '../../incomes/data/income_repository.dart' show calendarDate;
import '../../wallets/data/wallet_repository.dart';

BigInt dashboardMoney(Object? value) {
  final text = value as String;
  return text.startsWith('-')
      ? -parseWalletMoney(text.substring(1))
      : parseWalletMoney(text);
}

String signedMoney(BigInt value) =>
    value.isNegative ? '−${walletMoney(value.abs())}' : walletMoney(value);

List<T> _items<T>(Object? value, T Function(Map<String, dynamic>) parse) =>
    (value as List).map((row) => parse(row as Map<String, dynamic>)).toList();

void _currency(Map<String, dynamic> json) {
  if (json['currency'] != 'LKR') {
    throw const FormatException('Invalid currency');
  }
}

class DashboardWallet {
  DashboardWallet.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String?,
      name = json['name'] as String?,
      icon = json['icon'] as String?,
      color = json['color'] as String?,
      type = WalletType.parse(json['type']),
      balance = parseWalletMoney(json['balance'] as String);

  final String? id, name, icon, color;
  final WalletType type;
  final BigInt balance;
}

class DashboardOverview {
  DashboardOverview.fromJson(Map<String, dynamic> json)
    : month = json['month'] as String,
      balance = parseWalletMoney(json['current_total_balance'] as String),
      reserved = json['reserved_balance'] == null
          ? null
          : parseWalletMoney(json['reserved_balance'] as String),
      available = json['available_balance'] == null
          ? null
          : parseWalletMoney(json['available_balance'] as String),
      income = parseWalletMoney(json['monthly_income'] as String),
      expenses = parseWalletMoney(json['monthly_expenses'] as String),
      net = dashboardMoney(json['net_cash_flow']),
      activeWallets = json['active_wallet_count'] as int,
      breakdown = _items(json['wallet_breakdown'], DashboardWallet.fromJson),
      wallets = _items(json['wallets'], DashboardWallet.fromJson),
      recent = _items(json['recent_transactions'], ActivityEntry.fromJson) {
    _currency(json);
  }

  final String month;
  final BigInt balance, income, expenses, net;
  final BigInt? reserved, available;
  final int activeWallets;
  final List<DashboardWallet> breakdown, wallets;
  final List<ActivityEntry> recent;
}

class CashFlowMonth {
  CashFlowMonth.fromJson(Map<String, dynamic> json)
    : month = json['month'] as String,
      income = parseWalletMoney(json['income'] as String),
      expenses = parseWalletMoney(json['expenses'] as String),
      net = dashboardMoney(json['net_cash_flow']);

  final String month;
  final BigInt income, expenses, net;
}

class CategoryExpense {
  CategoryExpense.fromJson(Map<String, dynamic> json)
    : name = json['name'] as String,
      color = json['color'] as String?,
      active = json['is_active'] as bool,
      count = json['count'] as int,
      amount = parseWalletMoney(json['amount'] as String);

  final String name;
  final String? color;
  final bool active;
  final int count;
  final BigInt amount;
}

class ExpenseBreakdown {
  ExpenseBreakdown.fromJson(Map<String, dynamic> json)
    : total = parseWalletMoney(json['total_expenses'] as String),
      categories = _items(json['categories'], CategoryExpense.fromJson) {
    _currency(json);
  }

  final BigInt total;
  final List<CategoryExpense> categories;
}

enum ActivityKind {
  income('INCOME', 'Income', '/home/income'),
  expense('EXPENSE', 'Expense', '/home/expenses'),
  transfer('TRANSFER', 'Transfer', '/home/transfers'),
  reversal('TRANSFER_REVERSAL', 'Transfer reversal', '/home/transfers');

  const ActivityKind(this.code, this.label, this.route);
  final String code, label, route;
}

class ActivityEntry {
  ActivityEntry.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      title = json['title'] as String,
      kind = ActivityKind.values.firstWhere(
        (kind) => kind.code == json['type'],
      ),
      amount = parseWalletMoney(json['amount'] as String),
      date = DateTime.parse(json['transaction_date'] as String),
      category = _name(json['category']),
      wallet = _name(json['wallet']),
      source = _name(json['source_wallet']),
      destination = _name(json['destination_wallet']),
      status = json['status'] as String? {
    _currency(json);
  }

  static String? _name(Object? reference) =>
      (reference as Map<String, dynamic>?)?['name'] as String?;

  final String id, title;
  final ActivityKind kind;
  final BigInt amount;
  final DateTime date;
  final String? category, wallet, source, destination, status;

  String get route => '${kind.route}/$id';
  (ActivityKind, String) get identity => (kind, id);
}

typedef ActivityFilters = ({
  ActivityKind? kind,
  String? wallet,
  String search,
  DateTimeRangeValue? dates,
});
typedef DateTimeRangeValue = ({DateTime start, DateTime end});
const emptyActivityFilters = (
  kind: null,
  wallet: null,
  search: '',
  dates: null,
);

class ActivityPageData {
  ActivityPageData.fromJson(Map<String, dynamic> json)
    : items = _items(json['items'], ActivityEntry.fromJson),
      next = json['next_offset'] as int?;

  final List<ActivityEntry> items;
  final int? next;
}

class DashboardRepository {
  const DashboardRepository(this.client);
  final ApiClient client;

  Future<Map<String, dynamic>> _month(
    Endpoint endpoint,
    String access,
    String month,
  ) => client.send(endpoint, bearer: access, query: {'month': month});

  Future<DashboardOverview> overview(String access, String month) async =>
      DashboardOverview.fromJson(
        await _month(Endpoint.dashboardOverview, access, month),
      );

  Future<List<CashFlowMonth>> cashFlow(String access, String month) async {
    final json = await _month(Endpoint.dashboardCashFlow, access, month);
    _currency(json);
    return _items(json['months'], CashFlowMonth.fromJson);
  }

  Future<ExpenseBreakdown> breakdown(String access, String month) async =>
      ExpenseBreakdown.fromJson(
        await _month(Endpoint.dashboardBreakdown, access, month),
      );

  Future<Map<String, dynamic>> planning(String access, String month) async {
    final data = await _month(Endpoint.dashboardPlanning, access, month);
    if (data['budget'] is! Map<String, dynamic> ||
        data['bills'] is! Map<String, dynamic> ||
        data['unread_notifications'] is! int ||
        !const [
          'budget_warnings',
          'savings',
          'upcoming_bills',
          'due_bills',
          'overdue_bills',
          'due_recurring',
        ].every((key) => data[key] is List)) {
      throw const FormatException('Invalid planning summary.');
    }
    return data;
  }

  Future<Map<String, dynamic>> syncNotifications(String access) =>
      client.send(Endpoint.syncNotifications, bearer: access);

  Future<ActivityPageData> activity(
    String access,
    ActivityFilters filters,
    int offset,
  ) async => ActivityPageData.fromJson(
    await client.send(
      Endpoint.dashboardTransactions,
      bearer: access,
      query: {
        'offset': '$offset',
        'limit': '30',
        if (filters.kind case final kind?) 'type': kind.code,
        'wallet_id': ?filters.wallet,
        if (filters.search.isNotEmpty) 'q': filters.search,
        if (filters.dates case final dates?) ...{
          'date_from': calendarDate(dates.start),
          'date_to': calendarDate(dates.end),
        },
      },
    ),
  );
}
