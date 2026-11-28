import '../../../core/network/api_client.dart';
import '../../wallets/data/wallet_repository.dart';

class SavingsGoal {
  SavingsGoal.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      description = json['description'] as String?,
      targetDate = json['target_date'] as String?,
      icon = json['icon'] as String,
      color = json['color'] as String,
      target = parseWalletMoney(json['target'] as String),
      allocated = parseWalletMoney(json['allocated'] as String),
      remaining = parseWalletMoney(json['remaining'] as String),
      status = json['status'] as String,
      version = json['version'] as int;

  final String id, name, status, icon, color;
  final String? description, targetDate;
  final BigInt target, allocated, remaining;
  final int version;
}

class SavingsMovement {
  SavingsMovement.fromJson(Map<String, dynamic> json)
    : kind = json['kind'] as String,
      date = json['movement_date'] as String,
      note = json['note'] as String?,
      amount = parseWalletMoney(json['amount'] as String);
  final String kind, date;
  final String? note;
  final BigInt amount;
}

class SavingsSummary {
  SavingsSummary.fromJson(Map<String, dynamic> json)
    : reserved = parseWalletMoney(json['total_reserved'] as String),
      available = parseWalletMoney(json['total_available'] as String),
      total = parseWalletMoney(json['total_wallet_balance'] as String);
  final BigInt reserved, available, total;
}

typedef SavingsPending = ({
  String goalId,
  String key,
  bool release,
  Map<String, Object?> body,
});

class SavingsRepository {
  SavingsRepository(this.api);
  final ApiClient api;
  SavingsPending? pending;

  Future<SavingsSummary> summary(String access) async =>
      SavingsSummary.fromJson(
        await api.send(Endpoint.savingsSummary, bearer: access),
      );

  Future<({List<SavingsGoal> items, int? next})> list(
    String access,
    bool archived,
    int offset,
  ) async {
    final result = await api.send(
      Endpoint.savingsGoals,
      bearer: access,
      query: {'archived': '$archived', 'offset': '$offset'},
    );
    return (
      items: (result['items'] as List)
          .map((row) => SavingsGoal.fromJson(row))
          .toList(),
      next: result['next_offset'] as int?,
    );
  }

  Future<SavingsGoal> goal(String access, String id) async =>
      SavingsGoal.fromJson(
        await api.send(Endpoint.savingsGoal, bearer: access, savingsId: id),
      );

  Future<({List<SavingsMovement> items, int? next})> history(
    String access,
    String id,
    int offset,
  ) async {
    final result = await api.send(
      Endpoint.savingsHistory,
      bearer: access,
      savingsId: id,
      query: {'offset': '$offset'},
    );
    return (
      items: (result['items'] as List)
          .map((row) => SavingsMovement.fromJson(row))
          .toList(),
      next: result['next_offset'] as int?,
    );
  }

  Future<void> save(
    String access,
    Map<String, Object?> data,
    SavingsGoal? goal,
  ) async {
    await api.send(
      goal == null ? Endpoint.createSavingsGoal : Endpoint.updateSavingsGoal,
      bearer: access,
      savingsId: goal?.id,
      body: {...data, if (goal != null) 'expected_version': goal.version},
    );
  }

  Future<void> archive(String access, SavingsGoal goal) async {
    await api.send(
      Endpoint.archiveSavingsGoal,
      bearer: access,
      savingsId: goal.id,
      expectedVersion: goal.version,
    );
  }

  Future<void> move(String access, SavingsPending movement) async {
    await api.send(
      movement.release ? Endpoint.releaseSavings : Endpoint.contributeSavings,
      bearer: access,
      savingsId: movement.goalId,
      idempotencyKey: movement.key,
      body: movement.body,
    );
  }
}
