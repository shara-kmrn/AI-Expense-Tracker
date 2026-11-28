import '../../../core/network/api_client.dart';
import '../../wallets/data/wallet_repository.dart';

class Schedule {
  Schedule.fromJson(Map<String, dynamic> data)
    : id = data['id'] as String,
      kind = data['kind'] as String,
      title = data['title'] as String,
      amount = parseWalletMoney(data['amount'] as String),
      wallet = data['wallet_id'] as String,
      category = data['category_id'] as String,
      note = data['note'] as String?,
      frequency = data['frequency'] as String,
      start = data['start_date'] as String,
      end = data['end_date'] as String?,
      next = data['next_date'] as String?,
      status = data['status'] as String,
      version = data['version'] as int;

  final String id, kind, title, wallet, category, frequency, start, status;
  final String? note, end, next;
  final BigInt amount;
  final int version;
}

class Occurrence {
  Occurrence.fromJson(Map<String, dynamic> data)
    : date = data['occurrence_date'] as String,
      income = data['income_id'] as String?,
      expense = data['expense_id'] as String?;
  final String date;
  final String? income, expense;
  String get route =>
      income == null ? '/home/expenses/$expense' : '/home/income/$income';
}

typedef PendingOccurrence = ({String schedule, String date, String key});

class RecurringRepository {
  RecurringRepository(this.client);
  final ApiClient client;
  PendingOccurrence? pending;

  Future<({List<Schedule> items, int? next})> list(
    String access,
    bool due,
    int offset,
  ) async {
    final response = await client.send(
      due ? Endpoint.recurringDue : Endpoint.recurringList,
      bearer: access,
      query: {'offset': '$offset'},
    );
    return (
      items: (response['items'] as List)
          .map((row) => Schedule.fromJson(row))
          .toList(),
      next: response['next_offset'] as int?,
    );
  }

  Future<({List<Occurrence> items, int? next})> history(
    String access,
    String id,
    int offset,
  ) async {
    final response = await client.send(
      Endpoint.recurringHistory,
      bearer: access,
      recurringId: id,
      query: {'offset': '$offset'},
    );
    return (
      items: (response['items'] as List)
          .map((row) => Occurrence.fromJson(row))
          .toList(),
      next: response['next_offset'] as int?,
    );
  }

  Future<Schedule> get(String access, String id) async => Schedule.fromJson(
    await client.send(Endpoint.recurringGet, bearer: access, recurringId: id),
  );

  Future<void> save(
    String access,
    Schedule? current,
    Map<String, Object?> body,
  ) async {
    await client.send(
      current == null ? Endpoint.recurringCreate : Endpoint.recurringUpdate,
      bearer: access,
      recurringId: current?.id,
      body: {...body, if (current != null) 'expected_version': current.version},
    );
  }

  Future<void> lifecycle(
    String access,
    Schedule current,
    Endpoint endpoint,
  ) async {
    await client.send(
      endpoint,
      bearer: access,
      recurringId: current.id,
      expectedVersion: current.version,
    );
  }

  Future<void> execute(String access, PendingOccurrence operation) async {
    await client.send(
      Endpoint.recurringExecute,
      bearer: access,
      recurringId: operation.schedule,
      idempotencyKey: operation.key,
      body: {'occurrence_date': operation.date},
    );
  }
}
