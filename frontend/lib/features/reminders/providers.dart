import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_providers.dart';
import '../home/data/dose_event_providers.dart';
import '../home/data/dose_event_repository.dart';
import '../medications/providers.dart';
import '../profile/data/profile_repository.dart';
import 'data/reminder_notifications.dart';

final reminderNotificationServiceProvider =
    Provider<ReminderNotificationService>((ref) {
      final database = ref.watch(localDatabaseProvider.future);
      return ReminderNotificationService(
        profile: ProfileRepository(database),
        medications: ref.watch(medicationRepositoryProvider),
        schedules: ref.watch(scheduleRepositoryProvider),
        doseEvents: ref.watch(doseEventRepositoryProvider),
        platform: FlutterReminderNotificationPlatform(),
        permission: PermissionHandlerNotificationGateway(),
        preferences: SharedPreferencesReminderStore(),
      );
    });

final reminderNotificationControllerProvider =
    NotifierProvider<ReminderNotificationController, ReminderNotificationState>(
      ReminderNotificationController.new,
    );

enum ReminderSyncStatus { idle, syncing, synced, failed }

class ReminderNotificationState {
  const ReminderNotificationState({
    this.initialized = false,
    this.enabled = false,
    this.showMedicationNames = false,
    this.permission = NotificationPermissionStatus.denied,
    this.syncStatus = ReminderSyncStatus.idle,
    this.scheduleConflicts = const [],
    this.lastSynchronized,
    this.message,
  });

  final bool initialized;
  final bool enabled;
  final bool showMedicationNames;
  final NotificationPermissionStatus permission;
  final ReminderSyncStatus syncStatus;
  final List<DoseScheduleConflict> scheduleConflicts;
  final DateTime? lastSynchronized;
  final String? message;

  ReminderNotificationState copyWith({
    bool? initialized,
    bool? enabled,
    bool? showMedicationNames,
    NotificationPermissionStatus? permission,
    ReminderSyncStatus? syncStatus,
    List<DoseScheduleConflict>? scheduleConflicts,
    DateTime? lastSynchronized,
    String? message,
  }) => ReminderNotificationState(
    initialized: initialized ?? this.initialized,
    enabled: enabled ?? this.enabled,
    showMedicationNames: showMedicationNames ?? this.showMedicationNames,
    permission: permission ?? this.permission,
    syncStatus: syncStatus ?? this.syncStatus,
    scheduleConflicts: scheduleConflicts ?? this.scheduleConflicts,
    lastSynchronized: lastSynchronized ?? this.lastSynchronized,
    message: message,
  );
}

class ReminderNotificationController
    extends Notifier<ReminderNotificationState> {
  bool _initializing = false;
  bool _syncing = false;
  bool _syncAgain = false;
  Future<void> _initialSync = Future.value();

  /// Completes when the synchronization started by [initialize] finishes.
  Future<void> get initialSync => _initialSync;

  void _update(
    ReminderNotificationState Function(ReminderNotificationState) change,
  ) {
    if (ref.mounted) state = change(state);
  }

  ReminderNotificationService get _service =>
      ref.read(reminderNotificationServiceProvider);

  @override
  ReminderNotificationState build() => const ReminderNotificationState();

  Future<String?> initialize({required void Function(String?) onTap}) async {
    if (state.initialized || _initializing) return null;
    _initializing = true;
    try {
      final payload = await _service.initialize(onTap: onTap);
      final preferences = await _service.loadPreferences();
      final permission = await _service.permissionStatus();
      state = state.copyWith(
        initialized: true,
        enabled: preferences.enabled,
        showMedicationNames: preferences.showMedicationNames,
        permission: permission,
        message:
            preferences.enabled &&
                permission != NotificationPermissionStatus.granted
            ? _permissionMessage(permission)
            : null,
      );
      _initialSync = synchronize();
      unawaited(_initialSync);
      return payload;
    } catch (error) {
      state = state.copyWith(
        initialized: true,
        syncStatus: ReminderSyncStatus.failed,
        message: _errorMessage(error),
      );
      return null;
    } finally {
      _initializing = false;
    }
  }

  Future<void> enableReminders() async {
    try {
      await _service.setEnabled(true);
      state = state.copyWith(enabled: true, message: null);
      var permission = await _service.permissionStatus();
      if (permission == NotificationPermissionStatus.denied) {
        permission = await _service.requestPermission();
      }
      state = state.copyWith(permission: permission);
      if (permission == NotificationPermissionStatus.granted) {
        await synchronize();
      } else {
        state = state.copyWith(
          syncStatus: ReminderSyncStatus.failed,
          message: _permissionMessage(permission),
        );
      }
    } catch (error) {
      state = state.copyWith(
        syncStatus: ReminderSyncStatus.failed,
        message: _errorMessage(error),
      );
    }
  }

  Future<void> disableReminders() async {
    try {
      await _service.setEnabled(false);
      if (state.syncStatus == ReminderSyncStatus.syncing) {
        _syncAgain = true;
      } else {
        await _service.cancelDoseNotifications();
      }
      state = state.copyWith(
        enabled: false,
        syncStatus: ReminderSyncStatus.idle,
        message: 'Medication reminders are disabled.',
      );
    } catch (error) {
      state = state.copyWith(
        syncStatus: ReminderSyncStatus.failed,
        message: _errorMessage(error),
      );
    }
  }

  Future<void> setShowMedicationNames(bool show) async {
    try {
      await _service.setShowMedicationNames(show);
      state = state.copyWith(showMedicationNames: show, message: null);
      if (state.enabled) await synchronize();
    } catch (error) {
      state = state.copyWith(
        syncStatus: ReminderSyncStatus.failed,
        message: _errorMessage(error),
      );
    }
  }

  Future<void> synchronize() async {
    if (_syncing) {
      _syncAgain = true;
      return;
    }
    _syncing = true;
    _update(
      (s) => s.copyWith(syncStatus: ReminderSyncStatus.syncing, message: null),
    );
    try {
      final generation = await _service.generateDoseEvents();
      _update((s) => s.copyWith(scheduleConflicts: generation.conflicts));
      final conflictNotice = _conflictMessage(generation.conflicts);
      final permission = await _service.permissionStatus();
      _update((s) => s.copyWith(permission: permission));
      if (!ref.mounted) return;
      if (!state.enabled) {
        await _service.synchronizeNotifications();
        _update(
          (s) => s.copyWith(
            syncStatus: ReminderSyncStatus.idle,
            message: _withConflict(
              'Local dose schedule is current. Android reminders are disabled.',
              conflictNotice,
            ),
          ),
        );
        return;
      }
      if (permission != NotificationPermissionStatus.granted) {
        _update(
          (s) => s.copyWith(
            syncStatus: ReminderSyncStatus.failed,
            message: _withConflict(
              _permissionMessage(permission),
              conflictNotice,
            ),
          ),
        );
        return;
      }
      final result = await _service.synchronizeNotifications();
      _update(
        (s) => s.copyWith(
          syncStatus: ReminderSyncStatus.synced,
          lastSynchronized: DateTime.now(),
          message: _withConflict(
            result.deferredCount == 0
                ? '${result.pendingCount} upcoming local reminders synchronized. '
                      'Android may delay inexact alarms.'
                : '${result.pendingCount} local reminders are pending; '
                      '${result.deferredCount} more are deferred to stay within '
                      'Android scheduling limits.',
            conflictNotice,
          ),
        ),
      );
    } catch (error) {
      _update(
        (s) => s.copyWith(
          syncStatus: ReminderSyncStatus.failed,
          message: _errorMessage(error),
        ),
      );
    } finally {
      _syncing = false;
      if (_syncAgain && ref.mounted) {
        _syncAgain = false;
        await synchronize();
      }
    }
  }

  Future<void> onLocalDataChanged() async {
    await synchronize();
  }

  Future<void> refreshAfterResume() async {
    try {
      await synchronize();
    } catch (error) {
      state = state.copyWith(
        syncStatus: ReminderSyncStatus.failed,
        message: _errorMessage(error),
      );
    }
  }

  Future<void> openNotificationSettings() async {
    try {
      await _service.openNotificationSettings();
      await refreshAfterResume();
    } catch (error) {
      state = state.copyWith(
        syncStatus: ReminderSyncStatus.failed,
        message: _errorMessage(error),
      );
    }
  }

  String _permissionMessage(NotificationPermissionStatus permission) =>
      switch (permission) {
        NotificationPermissionStatus.granted =>
          'Notification permission granted.',
        NotificationPermissionStatus.denied =>
          'Notifications are denied. Allow them in Android app settings.',
        NotificationPermissionStatus.permanentlyDenied => 'Notifications are permanently denied. Open Android app settings to allow them.',
        NotificationPermissionStatus.restricted =>
          'Notifications are restricted by the device.',
      };

  String _errorMessage(Object error) =>
      error.toString().replaceFirst('Exception: ', '');

  String? _conflictMessage(List<DoseScheduleConflict> conflicts) {
    if (conflicts.isEmpty) return null;
    return '${conflicts.length} scheduled dose occurrence(s) were not '
        'generated because the selected local time does not exist during a '
        'daylight-saving change. No time was shifted; edit the affected '
        'schedule to choose a valid time.';
  }

  String _withConflict(String message, String? conflictNotice) =>
      conflictNotice == null ? message : '$message $conflictNotice';
}
