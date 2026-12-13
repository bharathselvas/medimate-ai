class HealthProfile {
  const HealthProfile({
    required this.id,
    required this.timezone,
    this.fullName,
    this.age,
    this.dateOfBirth,
    this.sex,
  });

  final int id;
  final String timezone;
  final String? fullName;
  final int? age;
  final String? dateOfBirth;
  final String? sex;

  factory HealthProfile.fromJson(Map<String, dynamic> json) => HealthProfile(
    id: json['id'] as int,
    timezone: json['timezone'] as String,
    fullName: json['full_name'] as String?,
    age: json['age'] as int?,
    dateOfBirth: json['date_of_birth'] as String?,
    sex: json['sex'] as String?,
  );
}

class AllergyRecord {
  const AllergyRecord({
    required this.id,
    required this.name,
    this.reaction,
    this.severity,
    this.notes,
  });

  final int id;
  final String name;
  final String? reaction;
  final String? severity;
  final String? notes;

  factory AllergyRecord.fromJson(Map<String, dynamic> json) => AllergyRecord(
    id: json['id'] as int,
    name: json['name'] as String,
    reaction: json['reaction'] as String?,
    severity: json['severity'] as String?,
    notes: json['notes'] as String?,
  );
}

class ConditionRecord {
  const ConditionRecord({
    required this.id,
    required this.name,
    this.notes,
    this.diagnosedDate,
  });

  final int id;
  final String name;
  final String? notes;
  final String? diagnosedDate;

  factory ConditionRecord.fromJson(Map<String, dynamic> json) =>
      ConditionRecord(
        id: json['id'] as int,
        name: json['name'] as String,
        notes: json['notes'] as String?,
        diagnosedDate: json['diagnosed_date'] as String?,
      );
}

class ProfileOverview {
  const ProfileOverview({
    required this.allergies,
    required this.conditions,
    this.profile,
  });

  final HealthProfile? profile;
  final List<AllergyRecord> allergies;
  final List<ConditionRecord> conditions;
}
