import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

enum Endpoint {
  login('POST', 'auth/login', 200),
  register('POST', 'auth/register', 201),
  forgot('POST', 'auth/forgot-password', 202),
  reset('POST', 'auth/reset-password', 204),
  refresh('POST', 'auth/refresh', 200),
  logout('POST', 'auth/logout', 204),
  profile('GET', 'users/me', 200),
  editProfile('PATCH', 'users/me', 200),
  changePassword('POST', 'auth/change-password', 204),
  deleteAccount('DELETE', 'users/me', 204),
  chats('GET', 'assistant/conversations', 200),
  createChat('POST', 'assistant/conversations', 201),
  deleteChat('DELETE', 'assistant/conversations/{id}', 204),
  messages('GET', 'assistant/conversations/{id}/messages', 200),
  ask('POST', 'assistant/conversations/{id}/messages', 201),
  settings('GET', 'settings', 200),
  updateSettings('PATCH', 'settings', 200),
  analytics('GET', 'analytics/overview', 200),
  reportPdf('GET', 'reports/financial-summary/pdf', 200),
  reportCsv('GET', 'reports/transactions/csv', 200),
  notifications('GET', 'notifications', 200),
  unreadNotifications('GET', 'notifications/unread-count', 200),
  syncNotifications('POST', 'notifications/sync', 200),
  readNotification('PATCH', 'notifications/{id}/read', 200),
  readAllNotifications('POST', 'notifications/read-all', 200),
  dashboardPlanning('GET', 'dashboard/planning', 200),
  categories('GET', 'categories', 200),
  category('GET', 'categories/{id}', 200),
  createCategory('POST', 'categories', 201),
  updateCategory('PATCH', 'categories/{id}', 200),
  archiveCategory('DELETE', 'categories/{id}', 204),
  restoreCategory('POST', 'categories/{id}/restore', 200),
  wallets('GET', 'wallets', 200),
  walletSummary('GET', 'wallets/summary', 200),
  wallet('GET', 'wallets/{id}', 200),
  createWallet('POST', 'wallets', 201),
  updateWallet('PATCH', 'wallets/{id}', 200),
  archiveWallet('DELETE', 'wallets/{id}', 204),
  restoreWallet('POST', 'wallets/{id}/restore', 200),
  incomes('GET', 'incomes', 200),
  incomeSummary('GET', 'incomes/summary', 200),
  income('GET', 'incomes/{id}', 200),
  createIncome('POST', 'incomes', 201),
  updateIncome('PATCH', 'incomes/{id}', 200),
  deleteIncome('DELETE', 'incomes/{id}', 204),
  expenses('GET', 'expenses', 200),
  expenseSummary('GET', 'expenses/summary', 200),
  expense('GET', 'expenses/{id}', 200),
  createExpense('POST', 'expenses', 201),
  updateExpense('PATCH', 'expenses/{id}', 200),
  deleteExpense('DELETE', 'expenses/{id}', 204),
  transfers('GET', 'transfers', 200),
  transfer('GET', 'transfers/{id}', 200),
  createTransfer('POST', 'transfers', 201),
  reverseTransfer('POST', 'transfers/{id}/reverse', 201),
  dashboardOverview('GET', 'dashboard/overview', 200),
  dashboardCashFlow('GET', 'dashboard/cash-flow', 200),
  dashboardBreakdown('GET', 'dashboard/expense-breakdown', 200),
  dashboardTransactions('GET', 'dashboard/transactions', 200),
  budgets('GET', 'budgets', 200),
  budget('GET', 'budgets/{id}', 200),
  createBudget('POST', 'budgets', 201),
  updateBudget('PATCH', 'budgets/{id}', 200),
  archiveBudget('DELETE', 'budgets/{id}', 204),
  savingsGoals('GET', 'savings-goals', 200),
  savingsSummary('GET', 'savings-goals/summary', 200),
  savingsGoal('GET', 'savings-goals/{id}', 200),
  savingsHistory('GET', 'savings-goals/{id}/history', 200),
  createSavingsGoal('POST', 'savings-goals', 201),
  updateSavingsGoal('PATCH', 'savings-goals/{id}', 200),
  archiveSavingsGoal('POST', 'savings-goals/{id}/archive', 200),
  contributeSavings('POST', 'savings-goals/{id}/contributions', 201),
  releaseSavings('POST', 'savings-goals/{id}/withdrawals', 201),
  recurringList('GET', 'recurring-transactions', 200),
  recurringDue('GET', 'recurring-transactions/due', 200),
  recurringGet('GET', 'recurring-transactions/{id}', 200),
  recurringCreate('POST', 'recurring-transactions', 201),
  recurringUpdate('PATCH', 'recurring-transactions/{id}', 200),
  recurringHistory('GET', 'recurring-transactions/{id}/occurrences', 200),
  recurringExecute('POST', 'recurring-transactions/{id}/execute', 201),
  recurringPause('POST', 'recurring-transactions/{id}/pause', 200),
  recurringResume('POST', 'recurring-transactions/{id}/resume', 200),
  recurringCancel('POST', 'recurring-transactions/{id}/cancel', 200),
  billList('GET', 'bills', 200),
  billSummary('GET', 'bills/summary', 200),
  billGet('GET', 'bills/{id}', 200),
  billCreate('POST', 'bills', 201),
  billUpdate('PATCH', 'bills/{id}', 200),
  billCancel('POST', 'bills/{id}/cancel', 200),
  billPay('POST', 'bills/{id}/pay', 201),
  billHistory('GET', 'bills/{id}/payments', 200);

  const Endpoint(this.method, this.path, this.status);
  final String method;
  final String path;
  final int status;
}

class ApiFailure implements Exception {
  const ApiFailure(this.message, {this.status, this.uncertain = false});
  final String message;
  final int? status;
  final bool uncertain;
}

class ApiClient {
  ApiClient(
    String baseUrl,
    this._http, {
    required bool allowLocalHttp,
    this.timeout = const Duration(seconds: 12),
  }) : _base = _validate(baseUrl, allowLocalHttp);

  final http.Client _http;
  final Uri _base;
  final Duration timeout;

  static Uri _validate(String input, bool local) {
    final uri = Uri.tryParse(input);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        !const {'/api/v1', '/api/v1/'}.contains(uri.path) ||
        !(uri.scheme == 'https' ||
            (local &&
                uri.scheme == 'http' &&
                const {'localhost', '127.0.0.1'}.contains(uri.host)))) {
      throw const ApiFailure(
        'Configure a trusted HTTPS API URL ending in /api/v1.',
      );
    }
    return uri.replace(path: '/api/v1/');
  }

  Future<Map<String, dynamic>> send(
    Endpoint endpoint, {
    Map<String, Object?>? body,
    String? bearer,
    String? categoryId,
    String? walletId,
    String? incomeId,
    String? transferId,
    String? budgetId,
    String? savingsId,
    String? recurringId,
    String? billId,
    String? conversationId,
    String? notificationId,
    String? idempotencyKey,
    int? expectedVersion,
    Map<String, String>? query,
  }) async {
    final needsId = endpoint.path.contains('{id}');
    final isWallet = endpoint.path.startsWith('wallets/');
    final isIncome = endpoint.path.startsWith('incomes/');
    final isExpense = endpoint.path.startsWith('expenses/');
    final isTransfer = endpoint.path.startsWith('transfers/');
    final isBudget = endpoint.path.startsWith('budgets/');
    final isSavings = endpoint.path.startsWith('savings-goals/');
    final isRecurring = endpoint.path.startsWith('recurring-transactions/');
    final isBill = endpoint.path.startsWith('bills/');
    final id = endpoint.path.startsWith('assistant/')
        ? conversationId
        : endpoint == Endpoint.readNotification
        ? notificationId
        : isBill
        ? billId
        : isRecurring
        ? recurringId
        : isSavings
        ? savingsId
        : isBudget
        ? budgetId
        : isTransfer
        ? transferId
        : isIncome || isExpense
        ? incomeId
        : isWallet
        ? walletId
        : categoryId;
    if (needsId && (id == null || !_uuid.hasMatch(id))) {
      throw ApiFailure(
        isBill
            ? 'Bill not found.'
            : isRecurring
            ? 'Recurring schedule not found.'
            : isSavings
            ? 'Savings goal not found.'
            : isBudget
            ? 'Budget not found.'
            : isTransfer
            ? 'Transfer not found.'
            : isExpense
            ? 'Expense not found.'
            : isIncome
            ? 'Income not found.'
            : isWallet
            ? 'Wallet not found.'
            : 'Category not found.',
        status: 404,
      );
    }
    final path = needsId
        ? endpoint.path.replaceAll('{id}', id!)
        : endpoint.path;
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      endpoint.method,
      _base.resolve(path).replace(queryParameters: query),
      abortTrigger: abort.future,
    )..followRedirects = false;
    request.headers['Accept'] = 'application/json';
    if (bearer != null) request.headers['Authorization'] = 'Bearer $bearer';
    if ((endpoint == Endpoint.createIncome ||
            endpoint == Endpoint.createExpense ||
            endpoint == Endpoint.createTransfer ||
            endpoint == Endpoint.reverseTransfer ||
            endpoint == Endpoint.contributeSavings ||
            endpoint == Endpoint.releaseSavings ||
            endpoint == Endpoint.recurringExecute ||
            endpoint == Endpoint.billPay) &&
        idempotencyKey != null) {
      request.headers['Idempotency-Key'] = idempotencyKey;
    }
    if ((endpoint == Endpoint.deleteIncome ||
            endpoint == Endpoint.deleteExpense ||
            endpoint == Endpoint.archiveBudget ||
            endpoint == Endpoint.archiveSavingsGoal ||
            endpoint == Endpoint.recurringPause ||
            endpoint == Endpoint.recurringResume ||
            endpoint == Endpoint.recurringCancel ||
            endpoint == Endpoint.billCancel) &&
        expectedVersion != null) {
      request.headers['If-Match'] = '$expectedVersion';
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await _execute(endpoint, request, abort);
    if (response.statusCode == 204 || endpoint == Endpoint.forgot) {
      return const {};
    }
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is Map<String, dynamic>) return json;
    } on FormatException {
      // The response body can contain secrets and must not be surfaced.
    }
    throw const ApiFailure(
      'The service returned an unexpected response.',
      uncertain: true,
    );
  }

  Future<Uint8List> download(
    Endpoint endpoint, {
    required String bearer,
    required Map<String, String> query,
  }) async {
    final mime = switch (endpoint) {
      Endpoint.reportPdf => 'application/pdf',
      Endpoint.reportCsv => 'text/csv',
      _ => throw ArgumentError('Select a report export endpoint.'),
    };
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      endpoint.method,
      _base.resolve(endpoint.path).replace(queryParameters: query),
      abortTrigger: abort.future,
    )..followRedirects = false;
    request.headers['Accept'] = mime;
    request.headers['Authorization'] = 'Bearer $bearer';
    final response = await _execute(endpoint, request, abort, reportMime: mime);
    if (response.bodyBytes.isEmpty) {
      throw const ApiFailure('The service returned an invalid report.');
    }
    return response.bodyBytes;
  }

  Future<http.Response> _execute(
    Endpoint endpoint,
    http.AbortableRequest request,
    Completer<void> abort, {
    String? reportMime,
  }) async {
    late http.Response response;
    try {
      response = await _http
          .send(request)
          .then(
            (stream) => reportMime == null
                ? http.Response.fromStream(stream)
                : _readReport(endpoint, stream, reportMime),
          )
          .timeout(
            endpoint == Endpoint.ask ? const Duration(seconds: 50) : timeout,
            onTimeout: () {
              abort.complete();
              throw TimeoutException('API timeout');
            },
          );
    } on TimeoutException {
      throw const ApiFailure(
        'The request timed out. Check your connection.',
        uncertain: true,
      );
    } on http.ClientException {
      throw const ApiFailure(
        'Could not connect to the service.',
        uncertain: true,
      );
    }
    if (response.statusCode != endpoint.status) {
      throw _failure(endpoint, response);
    }
    return response;
  }

  Future<http.Response> _readReport(
    Endpoint endpoint,
    http.StreamedResponse response,
    String mime,
  ) async {
    const limit = 8 * 1024 * 1024;
    final valid =
        response.headers['content-type']?.split(';').first == mime &&
        (response.contentLength ?? 0) <= limit;
    if (response.statusCode != endpoint.status || !valid) {
      await response.stream.listen((_) {}).cancel();
      if (response.statusCode != endpoint.status) {
        throw _failure(endpoint, http.Response('', response.statusCode));
      }
      throw const ApiFailure('The service returned an invalid report.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > limit) {
        throw const ApiFailure('The report exceeds the download limit.');
      }
      bytes.add(chunk);
    }
    return http.Response.bytes(bytes.takeBytes(), response.statusCode);
  }

  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  ApiFailure _failure(Endpoint endpoint, http.Response response) {
    final code = response.statusCode;
    final message = switch (code) {
      400 when endpoint == Endpoint.reset =>
        'That recovery code is invalid or expired.',
      400 when endpoint == Endpoint.changePassword =>
        'Check your current password and choose a different new password.',
      400 when endpoint == Endpoint.deleteAccount =>
        'Your current password was incorrect.',
      401 when endpoint == Endpoint.login => 'Email or password is incorrect.',
      401 => 'Your session ended. Sign in again.',
      409 when endpoint == Endpoint.register =>
        'An account could not be created with that email.',
      409
          when endpoint == Endpoint.createCategory ||
              endpoint == Endpoint.updateCategory =>
        'That name is already reserved for this type. Check archived categories.',
      403
          when endpoint == Endpoint.updateCategory ||
              endpoint == Endpoint.archiveCategory ||
              endpoint == Endpoint.restoreCategory =>
        'Default categories are protected.',
      404
          when endpoint == Endpoint.category ||
              endpoint == Endpoint.updateCategory ||
              endpoint == Endpoint.archiveCategory ||
              endpoint == Endpoint.restoreCategory =>
        'Category not found.',
      422
          when endpoint == Endpoint.reportPdf ||
              endpoint == Endpoint.reportCsv =>
        'Check the filters or choose a shorter reporting period.',
      422 when endpoint == Endpoint.analytics =>
        'Choose a range of up to 366 days and matching filters.',
      422 => 'Check the information you entered.',
      404 when endpoint.path.startsWith('wallets/') => 'Wallet not found.',
      409 when endpoint == Endpoint.createWallet =>
        'That wallet name is already reserved.',
      409 when endpoint == Endpoint.updateWallet => 'That name is already reserved or the wallet must be restored before editing.',
      409 when endpoint == Endpoint.archiveWallet =>
        'A wallet must have a zero balance before archiving.',
      404 when endpoint.path.startsWith('incomes') =>
        'The income or selected wallet or category is unavailable.',
      404 when endpoint.path.startsWith('expenses') =>
        'The expense or selected wallet or category is unavailable.',
      409 when endpoint.path.startsWith('expenses') => _incomeConflict(
        response,
        expense: true,
      ),
      409 when endpoint.path.startsWith('incomes') => _incomeConflict(response),
      409
          when const [
            'budgets',
            'savings-goals',
            'recurring-transactions',
            'bills',
          ].contains(endpoint.path.split('/').first) =>
        _knownConflict(
          response,
          const {
            'Insufficient available wallet balance':
                'The selected wallet has insufficient available funds.',
            'Insufficient wallet balance':
                'The selected wallet has insufficient funds.',
            'An active budget already exists for this month and scope':
                'An active budget already exists for this month and scope.',
            'Release all reserved funds before archiving this goal':
                'Release all reserved funds before archiving this goal.',
            'Release exceeds this wallet\'s reservation for the goal':
                'The amount exceeds this wallet’s reservation for the goal.',
            'Contribution exceeds the remaining savings target':
                'The amount exceeds the remaining savings target.',
            'This occurrence is no longer eligible or not yet due':
                'This occurrence is no longer eligible or not yet due.',
            'This bill is no longer unpaid': 'This bill is no longer unpaid.',
          },
          'This operation conflicts with current financial data. Reload and try again.',
        ),
      404 when endpoint == Endpoint.budget => 'Budget not found.',
      404 when endpoint.path.startsWith('transfers') =>
        'The transfer or wallet could not be found.',
      409 when endpoint.path.startsWith('transfers') => _knownConflict(
        response,
        const {
          'Insufficient wallet balance':
              'The sending wallet has insufficient funds.',
          'Insufficient available wallet balance': 'The sending wallet has insufficient available funds after savings reservations.',
          'Wallet balance would exceed its maximum':
              'The receiving wallet would exceed its balance limit.',
          'Select an active wallet': 'Both wallets must be active. Restore archived wallets before continuing.',
          'Transfer already reversed':
              'This transfer has already been reversed.',
          'A reversal cannot be reversed':
              'Compensating transfers cannot be reversed.',
          'This operation key already belongs to a different request': 'This operation conflicts with a previous submission. Check transfer history.',
        },
        'Transfer conflicts with current wallet data.',
      ),
      429 => 'Too many requests. Wait a moment and try again.',
      _ => 'The service could not complete your request.',
    };
    return ApiFailure(message, status: code, uncertain: code >= 500);
  }

  String _incomeConflict(http.Response response, {bool expense = false}) {
    final known = {
      'Expense changed. Reload it before continuing.':
          'Expense changed. Reload it before continuing.',
      'Insufficient wallet balance':
          'The wallet has insufficient funds for this expense.',
      'Insufficient available wallet balance':
          'This change would spend reserved savings.',
      'Bill payment expenses are immutable':
          'Expenses linked to bill payments are read-only.',
      'Select an active expense category': 'Select an active expense category.',
      'Income changed. Reload it before continuing.':
          'Income changed. Reload it before continuing.',
      'Wallet balance is too low to reverse this income':
          'The wallet balance is too low to reverse this income.',
      'Wallet balance would exceed its maximum':
          'The wallet balance would exceed its maximum.',
      'Restore the wallet before changing its balance':
          'Restore the wallet before changing its balance.',
      'Select an active wallet': 'Select an active wallet.',
      'Select an active income category': 'Select an active income category.',
      'This operation key already belongs to a different request':
          'This operation key belongs to a different request. Check your ${expense ? 'expense' : 'income'} history.',
    };
    return _knownConflict(
      response,
      known,
      '${expense ? 'Expense' : 'Income'} conflicts with current data. Reload and check your selection.',
    );
  }

  String _knownConflict(
    http.Response response,
    Map<String, String> known,
    String fallback,
  ) {
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is Map<String, dynamic>) {
        final message = known[data['detail']];
        if (message != null) return message;
      }
    } on FormatException {
      // Only known, sanitized messages are displayed.
    }
    return fallback;
  }
}
