import 'package:timezone/timezone.dart' as timezone;

import '../../home/data/dose_event.dart';
import '../../home/data/dose_event_repository.dart';
import '../../medications/data/medication.dart';
import '../../medications/data/medication_repository.dart';
import '../../medications/data/schedule_repository.dart';
import '../../profile/data/profile_repository.dart';
import '../../reminders/data/profile_time.dart';
import 'personal_context.dart';

class PersonalContextService {
  const PersonalContextService({
    required ProfileRepository profile,
    required MedicationRepository medications,
    required ScheduleRepository schedules,
    required DoseEventRepository doses,
    DateTime Function()? clock,
  }) : _profile = profile,
       _medications = medications,
       _schedules = schedules,
       _doses = doses,
       _clock = clock ?? DateTime.now;

  final ProfileRepository _profile;
  final MedicationRepository _medications;
  final ScheduleRepository _schedules;
  final DoseEventRepository _doses;
  final DateTime Function() _clock;

  Future<PersonalContextSnapshot> prepare(
    PersonalContextSelection selection, {
    required bool sharingAllowed,
  }) async {
    if (selection.isEmpty) {
      return PersonalContextSnapshot(
        shared: sharingAllowed,
        sections: const [],
      );
    }
    if (!sharingAllowed) {
      return PersonalContextSnapshot(
        shared: false,
        sections: [
          for (final kind in selection.categories)
            PersonalContextSection(
              kind: kind,
              status: PersonalContextStatus.notShared,
            ),
        ],
      );
    }

    final sections = <PersonalContextSection>[];
    for (final kind in selection.categories) {
      sections.add(await _load(kind, selection.profileFields));
    }
    return PersonalContextSnapshot(shared: true, sections: sections);
  }

  Future<PersonalContextSection> _load(
    PersonalContextKind kind,
    Set<String> profileFields,
  ) async {
    try {
      final records = switch (kind) {
        PersonalContextKind.profile => await _profileRecords(profileFields),
        PersonalContextKind.medications => await _medicationRecords(),
        PersonalContextKind.allergies => await _allergyRecords(),
        PersonalContextKind.conditions => await _conditionRecords(),
        PersonalContextKind.schedules => await _scheduleRecords(),
        PersonalContextKind.todayDoses => await _todayDoseRecords(),
        PersonalContextKind.doseHistory => await _doseHistoryRecords(),
        PersonalContextKind.upcomingDoses => await _upcomingDoseRecords(),
      };
      return PersonalContextSection(
        kind: kind,
        status: records.isEmpty
            ? PersonalContextStatus.empty
            : PersonalContextStatus.available,
        records: records,
      );
    } on Exception {
      return PersonalContextSection(
        kind: kind,
        status: PersonalContextStatus.unavailable,
      );
    }
  }

  Future<List<Map<String, Object?>>> _profileRecords(Set<String> fields) async {
    final profile = await _profile.profile();
    if (profile == null) return const [];
    final values = <String, Object?>{};
    if (fields.contains('full_name')) values['name'] = profile.fullName;
    if (fields.contains('age')) values['age'] = profile.age;
    if (fields.contains('sex')) values['sex'] = profile.sex;
    if (fields.contains('date_of_birth')) {
      values['dateOfBirth'] = profile.dateOfBirth;
    }
    final populated = Map<String, Object?>.fromEntries(
      values.entries.where((entry) => entry.value != null),
    );
    return populated.isEmpty ? const [] : [populated];
  }

  Future<List<Map<String, Object?>>> _medicationRecords() async {
    final today = await _profileDate();
    final items = await _medications.list(status: 'active');
    return items
        .where((item) => _isCurrent(item, today))
        .take(20)
        .map(_medicationJson)
        .toList();
  }

  Future<List<Map<String, Object?>>> _allergyRecords() async =>
      (await _profile.allergies())
          .take(30)
          .map(
            (item) => {
              'name': item.name,
              if (item.reaction != null) 'reaction': item.reaction,
              if (item.severity != null) 'severity': item.severity,
            },
          )
          .toList();

  Future<List<Map<String, Object?>>> _conditionRecords() async =>
      (await _profile.conditions())
          .take(30)
          .map(
            (item) => {
              'name': item.name,
              if (item.diagnosedDate != null)
                'diagnosedDate': item.diagnosedDate,
            },
          )
          .toList();

  Future<List<Map<String, Object?>>> _scheduleRecords() async {
    final today = await _profileDate();
    final medications = await _medications.list(status: 'active');
    final currentById = {
      for (final item in medications)
        if (_isCurrent(item, today)) item.id: item,
    };
    final schedules = await _schedules.list();
    return schedules
        .where(
          (schedule) =>
              schedule.isActive &&
              currentById.containsKey(schedule.medicationId),
        )
        .take(30)
        .map(
          (schedule) => {
            'medication': currentById[schedule.medicationId]!.name,
            'time': schedule.scheduledTime,
            'weekdays': schedule.recurrenceDays,
            'dose': schedule.doseQuantity,
            'unit': schedule.doseUnit,
            'startDate': _dateOnly(schedule.startDate),
            if (schedule.endDate != null)
              'endDate': _dateOnly(schedule.endDate!),
          },
        )
        .toList();
  }

  Future<List<Map<String, Object?>>> _todayDoseRecords() async {
    final today = await _profileDate();
    await _doses.generate(startDate: today, endDate: today);
    return _doseJson(await _doses.today());
  }

  Future<List<Map<String, Object?>>> _doseHistoryRecords() async {
    final today = await _profileDate();
    final from = today.subtract(const Duration(days: 30));
    final items = await _doses.list(startDate: from, endDate: today);
    return _doseJson(items.reversed.take(20).toList());
  }

  Future<List<Map<String, Object?>>> _upcomingDoseRecords() async {
    final today = await _profileDate();
    final through = today.add(const Duration(days: 30));
    await _doses.generate(startDate: today, endDate: through);
    final now = _clock().toUtc();
    final items = await _doses.list(
      startDate: today,
      endDate: through,
      status: 'scheduled',
    );
    final valid = items
        .where((event) => event.scheduledAt.isAfter(now))
        .take(10)
        .toList();
    return _doseJson(valid);
  }

  Future<DateTime> _profileDate() async {
    final zone = await _profile.timezone();
    return currentDateInTimezone(zone, now: _clock().toUtc());
  }

  List<Map<String, Object?>> _doseJson(List<DoseEvent> events) =>
      events.map((event) {
        final local = timezone.TZDateTime.from(
          event.scheduledAt,
          timezoneLocation(event.timezone),
        );
        return {
          'medication': event.medicationName,
          'scheduledAt': local.toIso8601String(),
          'status': event.status,
          'dose': event.quantity,
          'unit': event.unit,
          if (event.actualTakenAt != null)
            'actualTakenAt': event.actualTakenAt!.toUtc().toIso8601String(),
        };
      }).toList();

  Map<String, Object?> _medicationJson(Medication item) => {
    'name': item.name,
    if (item.genericName != null) 'genericName': item.genericName,
    if (item.strength != null) 'strength': item.strength,
    if (item.dosageForm != null) 'dosageForm': item.dosageForm,
    if (item.route != null) 'route': item.route,
    if (item.instructions.isNotEmpty)
      'instructions': _bounded(item.instructions, 1000),
    if (item.startDate != null) 'startDate': _dateOnly(item.startDate!),
    if (item.endDate != null) 'endDate': _dateOnly(item.endDate!),
    'status': item.status,
  };

  bool _isCurrent(Medication item, DateTime date) {
    final today = _day(date);
    return item.status == 'active' &&
        (item.startDate == null || !_day(item.startDate!).isAfter(today)) &&
        (item.endDate == null || !_day(item.endDate!).isBefore(today));
  }

  DateTime _day(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  String _dateOnly(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String _bounded(String value, int maxLength) =>
      value.length <= maxLength ? value : value.substring(0, maxLength);
}
