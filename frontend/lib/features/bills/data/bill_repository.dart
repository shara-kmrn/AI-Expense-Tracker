import '../../../core/network/api_client.dart';
import '../../wallets/data/wallet_repository.dart';

class Bill {
  Bill.fromJson(Map<String, dynamic> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      amount = parseWalletMoney(data['amount'] as String),
      due = data['due_date'] as String,
      state = data['due_status'] as String,
      provider = data['provider'] as String?,
      description = data['description'] as String?,
      category = data['category_id'] as String,
      wallet = data['preferred_wallet_id'] as String?,
      version = data['version'] as int;

  final String id, title, due, state, category;
  final String? provider, description, wallet;
  final BigInt amount;
  final int version;
  bool get unpaid => state != 'PAID' && state != 'CANCELLED';
}

class BillPayment {
  BillPayment.fromJson(Map<String, dynamic> data)
    : expense = data['expense_id'] as String,
      date = data['payment_date'] as String,
      amount = parseWalletMoney(data['amount'] as String);
  final String expense, date;
  final BigInt amount;
}

class BillSummary {
  BillSummary.fromJson(Map<String, dynamic> data)
    : outstanding = parseWalletMoney(data['outstanding'] as String),
      upcoming = data['upcoming'] as int,
      today = data['due_today'] as int,
      overdue = data['overdue'] as int;
  final BigInt outstanding;
  final int upcoming, today, overdue;
}

typedef PendingBillPayment = ({
  String id,
  String key,
  Map<String, Object?> data,
});

class BillRepository {
  BillRepository(this.api);
  final ApiClient api;
  PendingBillPayment? pending;

  Future<({List<Bill> items, int? next})> list(
    String access,
    String? status,
    int offset,
  ) async {
    final data = await api.send(
      Endpoint.billList,
      bearer: access,
      query: {'offset': '$offset', 'status': ?status},
    );
    return (
      items: (data['items'] as List).map((row) => Bill.fromJson(row)).toList(),
      next: data['next_offset'] as int?,
    );
  }

  Future<BillSummary> summary(String access) async => BillSummary.fromJson(
    await api.send(Endpoint.billSummary, bearer: access),
  );

  Future<Bill> get(String access, String id) async => Bill.fromJson(
    await api.send(Endpoint.billGet, bearer: access, billId: id),
  );

  Future<List<BillPayment>> payments(String access, String id) async {
    final data = await api.send(
      Endpoint.billHistory,
      bearer: access,
      billId: id,
    );
    return (data['items'] as List)
        .map((row) => BillPayment.fromJson(row))
        .toList();
  }

  Future<void> save(
    String access,
    Bill? current,
    Map<String, Object?> body,
  ) async {
    await api.send(
      current == null ? Endpoint.billCreate : Endpoint.billUpdate,
      bearer: access,
      billId: current?.id,
      body: {...body, if (current != null) 'expected_version': current.version},
    );
  }

  Future<void> cancel(String access, Bill bill) async {
    await api.send(
      Endpoint.billCancel,
      bearer: access,
      billId: bill.id,
      expectedVersion: bill.version,
    );
  }

  Future<void> pay(String access, PendingBillPayment operation) async {
    await api.send(
      Endpoint.billPay,
      bearer: access,
      billId: operation.id,
      idempotencyKey: operation.key,
      body: operation.data,
    );
  }
}
