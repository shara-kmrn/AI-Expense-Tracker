import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../core/network/api_client.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../settings/settings_controller.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage(this.auth, {super.key});
  final AuthController auth;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.auth.loadProfile();
    } on ApiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load your profile.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.auth,
    builder: (context, _) {
      final user = widget.auth.user;
      return AuthScreenLayout(
        title: 'My profile',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppSectionHeader(
              'My profile',
              'Your personal account information.',
            ),
            const SizedBox(height: AppSpacing.lg),
            if (_error != null) ...[
              AppErrorMessage(_error!),
              AppSecondaryButton('Try again', onPressed: _load),
            ],
            if (_loading)
              const LinearProgressIndicator(semanticsLabel: 'Loading profile'),
            if (user != null) ...[
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      backgroundColor: AppColors.forTheme(
                        context,
                        AppColors.selected,
                      ),
                      foregroundColor: AppColors.forTheme(
                        context,
                        AppColors.champagne,
                      ),
                      child: const Icon(Icons.person_outline),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(user.fullName, style: AppTypography.section),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      user.email,
                      style: TextStyle(
                        color: AppColors.forTheme(context, AppColors.muted),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              AppPrimaryButton(
                'Edit profile',
                onPressed: _loading
                    ? null
                    : () => context.push('/home/profile/edit'),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class SettingsPage extends StatefulWidget {
  const SettingsPage(
    this.auth, {
    required this.canDelete,
    this.settings,
    super.key,
  });
  final AuthController auth;
  final bool canDelete;
  final SettingsController? settings;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _busy = false;

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final accepted = await confirmAction(
        context,
        title: 'Sign out?',
        description: 'You will need to sign in again on this device.',
        action: 'Sign out',
      );
      if (accepted && mounted) await widget.auth.logout();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _tile(
    String title,
    IconData icon,
    VoidCallback action, {
    bool destructive = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final color = destructive ? scheme.error : scheme.primary;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(title),
      textColor: destructive ? color : scheme.onSurface,
      trailing: const Icon(Icons.chevron_right),
      onTap: _busy ? null : action,
    );
  }

  @override
  Widget build(BuildContext context) => AuthScreenLayout(
    title: 'Settings',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppSectionHeader(
          'Settings',
          'Manage your account and app preferences.',
        ),
        const SizedBox(height: AppSpacing.lg),
        if (widget.settings case final settings?)
          ListenableBuilder(
            listenable: settings,
            builder: (context, _) {
              final preferences = settings.preferences;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (settings.busy) const LinearProgressIndicator(),
                  if (settings.message case final message?)
                    Semantics(liveRegion: true, child: Text(message)),
                  if (preferences == null && !settings.busy)
                    TextButton(
                      onPressed: settings.load,
                      child: const Text('Reload preferences'),
                    ),
                  if (preferences != null) ...[
                    DropdownButtonFormField<ThemeMode>(
                      isExpanded: true,
                      key: ValueKey((preferences.theme, settings.message)),
                      initialValue: preferences.theme,
                      decoration: const InputDecoration(
                        labelText: 'Appearance',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: ThemeMode.dark,
                          child: Text('Dark'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.light,
                          child: Text('Light'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.system,
                          child: Text('System'),
                        ),
                      ],
                      onChanged: settings.busy
                          ? null
                          : (value) {
                              if (value != null) {
                                settings.save(
                                  'theme_mode',
                                  value.name.toUpperCase(),
                                );
                              }
                            },
                    ),
                    const ListTile(
                      title: Text('Accounting currency'),
                      subtitle: Text('Sri Lankan rupee (LKR)'),
                    ),
                    const ListTile(title: Text('Notification preferences')),
                    for (final alert
                        in UserPreferences.notificationLabels.entries)
                      SwitchListTile(
                        title: Text(alert.value),
                        value: preferences.alerts[alert.key]!,
                        onChanged: settings.busy
                            ? null
                            : (value) => settings.save(alert.key, value),
                      ),
                    DropdownButtonFormField<int>(
                      isExpanded: true,
                      key: ValueKey((
                        preferences.reminderDays,
                        settings.message,
                      )),
                      initialValue: preferences.reminderDays,
                      decoration: const InputDecoration(
                        labelText: 'Bill reminder lead time',
                      ),
                      items: [
                        for (var days = 0; days <= 30; days++)
                          DropdownMenuItem(
                            value: days,
                            child: Text(
                              days == 0 ? 'Due date only' : '$days days',
                            ),
                          ),
                      ],
                      onChanged: settings.busy
                          ? null
                          : (value) {
                              if (value != null) {
                                settings.save('bill_reminder_days', value);
                              }
                            },
                    ),
                    const SizedBox(height: AppSpacing.lg),
                  ],
                ],
              );
            },
          ),
        Card(
          child: Column(
            children: [
              _tile(
                'My profile',
                Icons.person_outline,
                () => context.push('/home/profile'),
              ),
              _tile(
                'Change password',
                Icons.lock_outline,
                () => context.push('/home/settings/password'),
              ),
              _tile(
                'Export data',
                Icons.download_outlined,
                () => context.push('/home/reports'),
              ),
              _tile('Sign out', Icons.logout, _logout),
              if (widget.canDelete)
                _tile(
                  'Delete account',
                  Icons.delete_outline,
                  () => context.push('/home/settings/delete'),
                  destructive: true,
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
