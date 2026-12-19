import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../auth/presentation/auth_controller.dart';

class UserPreferences {
  UserPreferences(Map<String, dynamic> data)
    : theme = switch (data['theme_mode']) {
        'LIGHT' => ThemeMode.light,
        'SYSTEM' => ThemeMode.system,
        _ => ThemeMode.dark,
      },
      version = data['version'] as int,
      reminderDays = data['bill_reminder_days'] as int,
      alerts = Map.unmodifiable({
        for (final key in notificationLabels.keys) key: data[key] as bool,
      });

  static const notificationLabels = {
    'notifications_enabled': 'In-app alerts',
    'budget_warning': 'Budget warnings',
    'budget_overspending': 'Budget limits and overspending',
    'bill_reminder': 'Upcoming and due bills',
    'bill_overdue': 'Overdue bills',
    'savings_milestone': 'Savings milestones',
    'recurring_reminder': 'Recurring transactions due',
  };

  final ThemeMode theme;
  final int version;
  final int reminderDays;
  final Map<String, bool> alerts;
}

class SettingsController extends ChangeNotifier {
  SettingsController(this.auth) {
    auth.addListener(_sessionChanged);
    _sessionChanged();
  }

  final AuthController auth;
  String? _owner;
  int _generation = 0;
  UserPreferences? preferences;
  bool busy = false;
  String? message;

  void _sessionChanged() {
    final owner = auth.stage == AuthStage.signedIn ? auth.user?.id : null;
    if (_owner == owner) return;
    _owner = owner;
    _generation++;
    preferences = null;
    message = null;
    busy = false;
    if (owner == null) {
      notifyListeners();
    } else {
      load();
    }
  }

  Future<UserPreferences> _read() async {
    final client = auth.repository.client;
    return UserPreferences(
      await auth.authenticatedRead(
        (access) => client.send(Endpoint.settings, bearer: access),
      ),
    );
  }

  Future<void> load() async {
    if (_owner == null || busy) return;
    final generation = _generation;
    busy = true;
    message = null;
    notifyListeners();
    try {
      final result = await _read();
      if (generation == _generation) preferences = result;
    } catch (_) {
      if (generation == _generation) message = 'Could not load preferences.';
    } finally {
      if (generation == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> save(String key, Object value) async {
    final current = preferences;
    if (_owner == null || current == null || busy) return;
    final generation = _generation;
    busy = true;
    message = null;
    notifyListeners();
    try {
      final client = auth.repository.client;
      final result = UserPreferences(
        await auth.authenticatedMutation(
          (access) => client.send(
            Endpoint.updateSettings,
            bearer: access,
            body: {'expected_version': current.version, key: value},
          ),
        ),
      );
      if (generation == _generation) {
        preferences = result;
        message = 'Preferences saved.';
      }
    } catch (_) {
      if (generation != _generation) return;
      message = 'Could not confirm the change. Preferences were refreshed.';
      try {
        final result = await _read();
        if (generation == _generation) preferences = result;
      } catch (_) {
        if (generation == _generation) {
          preferences = null;
          message = 'Could not confirm the change. Reload preferences.';
        }
      }
    } finally {
      if (generation == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    auth.removeListener(_sessionChanged);
    super.dispose();
  }
}
