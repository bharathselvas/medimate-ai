import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/reminder_notifications.dart';
import '../providers.dart';

class ReminderSettingsScreen extends ConsumerWidget {
  const ReminderSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(reminderNotificationControllerProvider);
    final controller = ref.read(
      reminderNotificationControllerProvider.notifier,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Reminder settings')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          SwitchListTile(
            key: const Key('enable-medication-reminders'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Medication reminders'),
            subtitle: const Text(
              'Schedule local alerts from medication schedules stored on this device.',
            ),
            value: state.enabled,
            onChanged: state.initialized
                ? (enabled) async {
                    if (enabled) {
                      final confirmed = await _explainPermission(context);
                      if (confirmed && context.mounted) {
                        await controller.enableReminders();
                      }
                    } else {
                      await controller.disableReminders();
                    }
                  }
                : null,
          ),
          const Divider(height: 28),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(_permissionIcon(state.permission)),
            title: const Text('Notification permission'),
            subtitle: Text(_permissionLabel(state.permission)),
            trailing: TextButton(
              key: const Key('open-notification-settings'),
              onPressed: state.initialized
                  ? controller.openNotificationSettings
                  : null,
              child: const Text('App settings'),
            ),
          ),
          SwitchListTile(
            key: const Key('show-medication-names'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Show medicine names'),
            subtitle: const Text(
              'When off, notifications use private generic wording.',
            ),
            value: state.showMedicationNames,
            onChanged: state.enabled ? controller.setShowMedicationNames : null,
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Schedule synchronization',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (state.syncStatus == ReminderSyncStatus.syncing)
                        const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    state.message ??
                        (state.lastSynchronized == null
                            ? 'Upcoming reminders have not been synchronized yet.'
                            : 'Last synchronized ${_formatTime(state.lastSynchronized!)}'),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    key: const Key('resynchronize-reminders'),
                    onPressed:
                        !state.initialized ||
                            state.syncStatus == ReminderSyncStatus.syncing
                        ? null
                        : controller.synchronize,
                    icon: const Icon(Icons.sync),
                    label: const Text('Synchronize now'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Reminders are generated from local schedules. Android may delay '
            'inexact alarms, and manufacturer battery controls can restrict '
            'background delivery. No delivery time is guaranteed.',
          ),
        ],
      ),
    );
  }

  Future<bool> _explainPermission(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Allow medication reminders?'),
          content: const Text(
            'MediMate AI will schedule private local notifications for your '
            'upcoming dose events. Notification permission is needed for '
            'Android to display them. Tapping a reminder will not mark a dose '
            'as taken.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      ) ??
      false;
}

IconData _permissionIcon(
  NotificationPermissionStatus status,
) => switch (status) {
  NotificationPermissionStatus.granted => Icons.notifications_active_outlined,
  NotificationPermissionStatus.permanentlyDenied ||
  NotificationPermissionStatus.restricted => Icons.notifications_off_outlined,
  NotificationPermissionStatus.denied => Icons.notifications_none_outlined,
};

String _permissionLabel(NotificationPermissionStatus status) =>
    switch (status) {
      NotificationPermissionStatus.granted => 'Allowed',
      NotificationPermissionStatus.denied => 'Not allowed',
      NotificationPermissionStatus.permanentlyDenied =>
        'Blocked. Allow notifications in Android app settings.',
      NotificationPermissionStatus.restricted => 'Restricted by the device',
    };

String _formatTime(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')} '
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}';
