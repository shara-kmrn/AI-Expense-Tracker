import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../incomes/data/income_repository.dart'
    show calendarDate, colomboToday;
import '../data/dashboard_repository.dart';

String dashboardError(Object error) =>
    error is ApiFailure ? error.message : 'Could not load financial data.';

class DashboardSection<T> {
  T? data;
  String? error;
  bool loading = false;

  void clear() {
    data = null;
    error = null;
    loading = false;
  }
}

class DashboardController extends ChangeNotifier {
  DashboardController(this.auth, this.repository) : _owner = auth.user?.id {
    auth.addListener(_accountChanged);
  }

  final AuthController auth;
  final DashboardRepository repository;
  final overview = DashboardSection<DashboardOverview>();
  final cashFlow = DashboardSection<List<CashFlowMonth>>();
  final breakdown = DashboardSection<ExpenseBreakdown>();
  final planning = DashboardSection<Map<String, dynamic>>();

  String month = calendarDate(colomboToday()).substring(0, 7);
  String? _owner;
  int _revision = 0;
  Future<void>? _refresh;

  void _accountChanged() {
    if (_owner == auth.user?.id) return;
    _owner = auth.user?.id;
    _clear();
    month = calendarDate(colomboToday()).substring(0, 7);
    notifyListeners();
  }

  void _clear() {
    _revision++;
    _refresh = null;
    overview.clear();
    cashFlow.clear();
    breakdown.clear();
    planning.clear();
  }

  Future<void> select(String selected) {
    if (month == selected) return Future.value();
    month = selected;
    _clear();
    return reload();
  }

  Future<void> reload() {
    if (_owner == null) return Future.value();
    if (_refresh case final pending?) return pending;
    final revision = ++_revision;
    final selected = month;
    overview.loading = cashFlow.loading = breakdown.loading = planning.loading =
        true;
    overview.error = cashFlow.error = breakdown.error = planning.error = null;
    final pending =
        Future.wait([
          _load(
            overview,
            revision,
            (access) => repository.overview(access, selected),
          ),
          _load(
            cashFlow,
            revision,
            (access) => repository.cashFlow(access, selected),
          ),
          _load(
            breakdown,
            revision,
            (access) => repository.breakdown(access, selected),
          ),
          _loadPlanning(revision, selected),
        ]).then((_) {
          if (revision == _revision) _refresh = null;
        });
    _refresh = pending;
    notifyListeners();
    return pending;
  }

  Future<void> _loadPlanning(int revision, String selected) async {
    try {
      await auth.authenticatedMutation(repository.syncNotifications);
    } catch (_) {
      // Planning data remains readable if evaluating new alerts fails.
    }
    if (revision == _revision) {
      await _load(
        planning,
        revision,
        (access) => repository.planning(access, selected),
      );
    }
  }

  Future<void> _load<T>(
    DashboardSection<T> section,
    int revision,
    Future<T> Function(String) request,
  ) async {
    try {
      final data = await auth.authenticatedRead(request);
      if (revision == _revision) section.data = data;
    } catch (error) {
      if (revision == _revision) section.error = dashboardError(error);
    } finally {
      if (revision == _revision) {
        section.loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _revision++;
    auth.removeListener(_accountChanged);
    super.dispose();
  }
}

class ActivityController extends ChangeNotifier {
  ActivityController(this.auth, this.repository) : _owner = auth.user?.id {
    auth.addListener(_accountChanged);
  }

  final AuthController auth;
  final DashboardRepository repository;
  ActivityFilters filters = emptyActivityFilters;
  List<ActivityEntry> items = [];
  bool loading = false, loaded = false;
  String? error;
  int? next;
  int _revision = 0;
  String? _owner;

  void _accountChanged() {
    if (_owner == auth.user?.id) return;
    _owner = auth.user?.id;
    filters = emptyActivityFilters;
    _clear();
    notifyListeners();
  }

  void _clear() {
    _revision++;
    items = [];
    next = null;
    loading = loaded = false;
    error = null;
  }

  Future<void> apply(ActivityFilters selected) {
    if (filters == selected) return Future.value();
    filters = selected;
    _clear();
    return reload();
  }

  Future<void> reload() => _load(0);
  Future<void> more() => next == null ? Future.value() : _load(next!);

  Future<void> _load(int offset) async {
    if (_owner == null || loading) return;
    final revision = ++_revision;
    final selected = filters;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final page = await auth.authenticatedRead(
        (access) => repository.activity(access, selected, offset),
      );
      if (revision != _revision) return;
      items = offset == 0
          ? page.items
          : {
              for (final item in [...items, ...page.items]) item.identity: item,
            }.values.toList();
      next = page.next;
      loaded = true;
    } catch (failure) {
      if (revision == _revision) error = dashboardError(failure);
    } finally {
      if (revision == _revision) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _revision++;
    auth.removeListener(_accountChanged);
    super.dispose();
  }
}
