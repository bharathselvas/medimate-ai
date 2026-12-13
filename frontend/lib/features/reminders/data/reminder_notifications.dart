import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart' as permissions;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as timezone_data;
import 'package:timezone/timezone.dart' as timezone;

import '../../home/data/dose_event.dart';
import '../../home/data/dose_event_repository.dart';
import '../../medications/data/medication_management_models.dart';
import '../../medications/data/medication_repository.dart';
import '../../medications/data/schedule_repository.dart';
import '../../profile/data/profile_repository.dart';
import 'profile_time.dart' show currentDateInTimezone, timezoneLocation;

const _notificationKind = 'medication_dose';
const _notificationTitle = 'Medication reminder';
const _channelId = 'medication_reminders';
const _channelName = 'Medication reminders';
const _channelDescription = 'Reminders for scheduled medication doses.';
// Keep a reserve below Android's per-app alarm limit for unrelated alarms.
const _maximumPendingDoseNotifications = 450;

class ReminderSyncResult {
  const ReminderSyncResult({
    required this.pendingCount,
    required this.deferredCount,
  });

  final int pendingCount;
  final int deferredCount;
}

enum NotificationPermissionStatus {
  granted,
  denied,
  permanentlyDenied,
  restricted,
}

class ReminderPreferences {
  const ReminderPreferences({
    required this.enabled,
    required this.showMedicationNames,
  });

  final bool enabled;
  final bool showMedicationNames;
}

class LocalNotificationRequest {
  const LocalNotificationRequest({required this.id, this.payload});

  final int id;
  final String? payload;
}

abstract interface class ReminderNotificationPlatform {
  Future<void> initialize({required void Function(String?) onTap});

  Future<String?> initialNotificationPayload();

  Future<List<LocalNotificationRequest>> pendingRequests();

  Future<bool> notificationsEnabled();

  Future<bool> openNotificationSettings();

  Future<void> scheduleDose({
    required DoseEvent event,
    required bool showMedicationName,
  });

  Future<void> cancel(int id);
}

abstract interface class NotificationPermissionGateway {
  Future<NotificationPermissionStatus> status();

  Future<NotificationPermissionStatus> request();
}

abstract interface class ReminderPreferenceStore {
  Future<ReminderPreferences> load();

  Future<void> setEnabled(bool enabled);

  Future<void> setShowMedicationNames(bool show);
}

class SharedPreferencesReminderStore implements ReminderPreferenceStore {
  static const _enabledKey = 'reminders.enabled';
  static const _showNamesKey = 'reminders.show_medication_names';

  Future<SharedPreferences> get _preferences => SharedPreferences.getInstance();

  @override
  Future<ReminderPreferences> load() async {
    final preferences = await _preferences;
    return ReminderPreferences(
      enabled: preferences.getBool(_enabledKey) ?? false,
      showMedicationNames: preferences.getBool(_showNamesKey) ?? false,
    );
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    await (await _preferences).setBool(_enabledKey, enabled);
  }

  @override
  Future<void> setShowMedicationNames(bool show) async {
    await (await _preferences).setBool(_showNamesKey, show);
  }
}

class FlutterReminderNotificationPlatform
    implements ReminderNotificationPlatform {
  FlutterReminderNotificationPlatform({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  @override
  Future<void> initialize({required void Function(String?) onTap}) async {
    timezone_data.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
      ),
      onDidReceiveNotificationResponse: (response) => onTap(response.payload),
    );
  }

  @override
  Future<String?> initialNotificationPayload() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    return details?.notificationResponse?.payload;
  }

  @override
  Future<List<LocalNotificationRequest>> pendingRequests() async {
    final requests = await _plugin.pendingNotificationRequests();
    return requests
        .map(
          (request) => LocalNotificationRequest(
            id: request.id,
            payload: request.payload,
          ),
        )
        .toList();
  }

  @override
  Future<bool> notificationsEnabled() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.areNotificationsEnabled() ?? true;
  }

  @override
  Future<bool> openNotificationSettings() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      return await android.openAppNotificationSettings() ?? false;
    }
    return permissions.openAppSettings();
  }

  @override
  Future<void> scheduleDose({
    required DoseEvent event,
    required bool showMedicationName,
  }) async {
    final location = timezoneLocation(event.timezone);
    final scheduledAt = timezone.TZDateTime.from(
      event.scheduledAt.toUtc(),
      location,
    );
    final dose = '${event.quantity} ${event.unit}';
    final body = showMedicationName
        ? "It's time for $dose of ${event.medicationName}."
        : "It's time for your scheduled dose: $dose.";
    final payload = _doseNotificationPayload(event, showMedicationName);

    await _plugin.zonedSchedule(
      id: event.id,
      title: _notificationTitle,
      body: body,
      scheduledDate: scheduledAt,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          visibility: NotificationVisibility.private,
          category: AndroidNotificationCategory.reminder,
          icon: 'ic_notification',
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);
}

class PermissionHandlerNotificationGateway
    implements NotificationPermissionGateway {
  @override
  Future<NotificationPermissionStatus> status() async =>
      _mapStatus(await permissions.Permission.notification.status);

  @override
  Future<NotificationPermissionStatus> request() async =>
      _mapStatus(await permissions.Permission.notification.request());

  NotificationPermissionStatus _mapStatus(permissions.PermissionStatus status) {
    if (status.isGranted || status.isLimited) {
      return NotificationPermissionStatus.granted;
    }
    if (status.isPermanentlyDenied) {
      return NotificationPermissionStatus.permanentlyDenied;
    }
    if (status.isRestricted) {
      return NotificationPermissionStatus.restricted;
    }
    return NotificationPermissionStatus.denied;
  }
}

class ReminderNotificationService {
  ReminderNotificationService({
    required this._profile,
    required this._medications,
    required this._schedules,
    required this._doseEvents,
    required this._platform,
    required this._permission,
    required this._preferences,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ProfileRepository _profile;
  final MedicationRepository _medications;
  final ScheduleRepository _schedules;
  final DoseEventRepository _doseEvents;
  final ReminderNotificationPlatform _platform;
  final NotificationPermissionGateway _permission;
  final ReminderPreferenceStore _preferences;
  final DateTime Function() _clock;

  Future<String?> initialize({required void Function(String?) onTap}) async {
    await _platform.initialize(onTap: onTap);
    return _platform.initialNotificationPayload();
  }

  Future<ReminderPreferences> loadPreferences() => _preferences.load();

  Future<NotificationPermissionStatus> permissionStatus() =>
      _effectivePermissionStatus(_permission.status());

  Future<NotificationPermissionStatus> requestPermission() =>
      _effectivePermissionStatus(_permission.request());

  Future<bool> openNotificationSettings() =>
      _platform.openNotificationSettings();

  Future<void> setEnabled(bool enabled) => _preferences.setEnabled(enabled);

  Future<void> setShowMedicationNames(bool show) =>
      _preferences.setShowMedicationNames(show);

  Future<DoseGenerationResult> generateDoseEvents({int horizonDays = 30}) =>
      _doseEvents.generateUpcoming(horizonDays: horizonDays);

  Future<void> cancelDoseNotifications() async {
    final pending = await _platform.pendingRequests();
    for (final request in pending) {
      if (_isDoseNotification(request.payload)) {
        await _platform.cancel(request.id);
      }
    }
  }

  Future<ReminderSyncResult> synchronize() async {
    await generateDoseEvents();
    return synchronizeNotifications();
  }

  Future<ReminderSyncResult> synchronizeNotifications() async {
    final preferences = await _preferences.load();
    if (!preferences.enabled) {
      await cancelDoseNotifications();
      return const ReminderSyncResult(pendingCount: 0, deferredCount: 0);
    }
    if (await permissionStatus() != NotificationPermissionStatus.granted) {
      final pending = await _platform.pendingRequests();
      return ReminderSyncResult(
        pendingCount: pending
            .where((item) => _isDoseNotification(item.payload))
            .length,
        deferredCount: 0,
      );
    }

    final profileTimezone = await _profile.timezone();
    final now = _clock().toUtc();
    final startDate = currentDateInTimezone(profileTimezone, now: now);
    final endDate = startDate.add(const Duration(days: 29));

    final schedules = await _schedules.list();
    final medications = await _medications.list();
    final activeSchedules = {
      for (final schedule in schedules)
        if (schedule.isActive) schedule.id: schedule,
    };
    final activeMedicationIds = {
      for (final medication in medications)
        if (medication.status == 'active') medication.id,
    };
    final upcoming = await _doseEvents.list(
      startDate: startDate,
      endDate: endDate,
      status: 'scheduled',
    );
    final validEvents =
        upcoming.where((event) {
          final scheduledAt = event.scheduledAt.toUtc();
          final schedule = event.scheduleId == null
              ? null
              : activeSchedules[event.scheduleId];
          return scheduledAt.isAfter(now) &&
              event.medicationId != null &&
              activeMedicationIds.contains(event.medicationId) &&
              schedule != null &&
              schedule.medicationId == event.medicationId &&
              _matchesCurrentSchedule(event, schedule, profileTimezone);
        }).toList()..sort((first, second) {
          final byTime = first.scheduledAt.compareTo(second.scheduledAt);
          return byTime != 0 ? byTime : first.id.compareTo(second.id);
        });

    final selected = validEvents
        .take(_maximumPendingDoseNotifications)
        .toList();
    final expectedById = {
      for (final event in selected)
        event.id: _doseNotificationPayload(
          event,
          preferences.showMedicationNames,
        ),
    };
    final pending = await _platform.pendingRequests();
    final pendingById = {
      for (final request in pending)
        if (_isDoseNotification(request.payload)) request.id: request,
    };
    for (final event in selected) {
      if (pendingById[event.id]?.payload != expectedById[event.id]) {
        await _platform.scheduleDose(
          event: event,
          showMedicationName: preferences.showMedicationNames,
        );
      }
    }

    final currentIds = expectedById.keys.toSet();
    for (final request in pending) {
      if (_isDoseNotification(request.payload) &&
          !currentIds.contains(request.id)) {
        await _platform.cancel(request.id);
      }
    }
    return ReminderSyncResult(
      pendingCount: selected.length,
      deferredCount: validEvents.length - selected.length,
    );
  }

  Future<NotificationPermissionStatus> _effectivePermissionStatus(
    Future<NotificationPermissionStatus> permissionFuture,
  ) async {
    final permission = await permissionFuture;
    if (permission == NotificationPermissionStatus.granted &&
        !await _platform.notificationsEnabled()) {
      return NotificationPermissionStatus.denied;
    }
    return permission;
  }
}

bool _matchesCurrentSchedule(
  DoseEvent event,
  MedicationSchedule schedule,
  String profileTimezone,
) {
  if (event.medicationId != schedule.medicationId ||
      !schedule.isActive ||
      !_sameLocalDateOrAfter(
        event.scheduledAt,
        schedule.startDate,
        profileTimezone,
      ) ||
      (schedule.endDate != null &&
          !_sameLocalDateOrBefore(
            event.scheduledAt,
            schedule.endDate!,
            profileTimezone,
          ))) {
    return false;
  }
  final localScheduledAt = timezone.TZDateTime.from(
    event.scheduledAt.toUtc(),
    timezoneLocation(profileTimezone),
  );
  const weekdays = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];
  return schedule.recurrenceDays.contains(
        weekdays[localScheduledAt.weekday - 1],
      ) &&
      _normalizeTime(event.scheduledTime) ==
          _normalizeTime(schedule.scheduledTime);
}

bool _sameLocalDateOrAfter(
  DateTime instant,
  DateTime date,
  String timezoneName,
) {
  final local = timezone.TZDateTime.from(
    instant.toUtc(),
    timezoneLocation(timezoneName),
  );
  return DateTime(
        local.year,
        local.month,
        local.day,
      ).compareTo(DateTime(date.year, date.month, date.day)) >=
      0;
}

bool _sameLocalDateOrBefore(
  DateTime instant,
  DateTime date,
  String timezoneName,
) {
  final local = timezone.TZDateTime.from(
    instant.toUtc(),
    timezoneLocation(timezoneName),
  );
  return DateTime(
        local.year,
        local.month,
        local.day,
      ).compareTo(DateTime(date.year, date.month, date.day)) <=
      0;
}

String _normalizeTime(String value) {
  final parts = value.split(':');
  if (parts.length < 2) return value;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  final second = parts.length > 2 ? int.tryParse(parts[2]) ?? 0 : 0;
  if (hour == null || minute == null) return value;
  return '${hour.toString().padLeft(2, '0')}:'
      '${minute.toString().padLeft(2, '0')}:'
      '${second.toString().padLeft(2, '0')}';
}

bool _isDoseNotification(String? payload) {
  if (payload == null) return false;
  try {
    final data = jsonDecode(payload);
    return data is Map<String, dynamic> && data['kind'] == _notificationKind;
  } on FormatException {
    return false;
  }
}

String _doseNotificationPayload(DoseEvent event, bool showMedicationName) =>
    jsonEncode({
      'kind': _notificationKind,
      'dose_event_id': event.id,
      'medication_id': event.medicationId,
      'signature': [
        event.scheduledAt.toUtc().toIso8601String(),
        event.quantity,
        event.unit,
        showMedicationName ? event.medicationName : '',
      ].join('|'),
    });

int? doseEventIdFromNotificationPayload(String? payload) {
  if (payload == null) return null;
  try {
    final data = jsonDecode(payload);
    if (data is! Map<String, dynamic> || data['kind'] != _notificationKind) {
      return null;
    }
    final eventId = data['dose_event_id'];
    return eventId is int && eventId > 0 ? eventId : null;
  } on FormatException {
    return null;
  }
}
