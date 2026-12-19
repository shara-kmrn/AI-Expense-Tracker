import '../../../core/network/api_client.dart';
import '../../wallets/data/wallet_repository.dart';

class Budget {
  Budget.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      category =
          (json['category'] as Map<String, dynamic>?)?['name'] as String?,
      month = json['month'] as String,
      amount = parseWalletMoney(json['amount'] as String),
      spent = parseWalletMoney(json['spent'] as String),
      remaining = parseWalletMoney(json['remaining'] as String),
      overspent = parseWalletMoney(json['overspent'] as String),
      threshold = json['warning_threshold'] as int,
      version = json['version'] as int,
      status = json['status'] as String,
      archived = json['archived_at'] != null;

  final String id, month, status;
  final String? category;
  final BigInt amount, spent, remaining, overspent;
  final int threshold, version;
  final bool archived;

  String get name => category ?? 'Overall budget';
}

typedef BudgetPageData = ({List<Budget> items, int? next});

class BudgetRepository {
  const BudgetRepository(this.client);
  final ApiClient client;

  Future<Budget> get(String access, String id) async => Budget.fromJson(
    await client.send(Endpoint.budget, bearer: access, budgetId: id),
  );

  Future<BudgetPageData> list(
    String access, {
    String? month,
    required bool archived,
    required int offset,
  }) async {
    final response = await client.send(
      Endpoint.budgets,
      bearer: access,
      query: {'archived': '$archived', 'offset': '$offset', 'month': ?month},
    );
    return (
      items: (response['items'] as List)
          .map((item) => Budget.fromJson(item as Map<String, dynamic>))
          .toList(),
      next: response['next_offset'] as int?,
    );
  }

  Future<void> save(
    String access,
    Map<String, Object?> fields, {
    Budget? current,
  }) async {
    await client.send(
      current == null ? Endpoint.createBudget : Endpoint.updateBudget,
      bearer: access,
      budgetId: current?.id,
      body: {
        ...fields,
        if (current != null) 'expected_version': current.version,
      },
    );
  }

  Future<void> archive(String access, Budget budget) async {
    await client.send(
      Endpoint.archiveBudget,
      bearer: access,
      budgetId: budget.id,
      expectedVersion: budget.version,
    );
  }
}
