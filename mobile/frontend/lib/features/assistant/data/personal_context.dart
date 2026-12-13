import 'dart:convert';

enum PersonalContextKind {
  profile,
  medications,
  allergies,
  conditions,
  schedules,
  todayDoses,
  doseHistory,
  upcomingDoses,
}

enum PersonalContextStatus { available, empty, unavailable, notShared }

class PersonalContextSelection {
  PersonalContextSelection({
    Set<PersonalContextKind> categories = const {},
    Set<String> profileFields = const {},
  }) : categories = Set.unmodifiable(categories),
       profileFields = Set.unmodifiable(profileFields);

  final Set<PersonalContextKind> categories;
  final Set<String> profileFields;

  bool get isEmpty => categories.isEmpty;

  factory PersonalContextSelection.forQuestion(String question) {
    final text = question.toLowerCase();
    if (GeminiEmergencyMatcher.isEmergency(text)) {
      return PersonalContextSelection();
    }

    final categories = <PersonalContextKind>{};
    final profileFields = <String>{};
    if (RegExp(
      r'\b(my allergies|what allergies do i have|do i have any allergies|recorded allergies)\b',
    ).hasMatch(text)) {
      categories.add(PersonalContextKind.allergies);
    }
    if (RegExp(
      r'\b(my conditions|what conditions do i have|medical conditions on file|my medical history)\b',
    ).hasMatch(text)) {
      categories.add(PersonalContextKind.conditions);
    }

    if (RegExp(r'\b(my name|what am i called)\b').hasMatch(text)) {
      categories.add(PersonalContextKind.profile);
      profileFields.add('full_name');
    }
    if (RegExp(r'\b(my age|how old am i|my birthday|date of birth)\b')
        .hasMatch(text)) {
      categories.add(PersonalContextKind.profile);
      profileFields.add(
        text.contains('birthday') || text.contains('date of birth')
            ? 'date_of_birth'
            : 'age',
      );
    }
    if (RegExp(r'\b(my sex|my gender)\b').hasMatch(text)) {
      categories.add(PersonalContextKind.profile);
      profileFields.add('sex');
    }

    final asksForMedication = RegExp(
      r"\b(my|i take|i am taking|i'm taking|i have been prescribed)\s+"
      r'(medicines?|medications?|prescriptions?|meds)\b|'
      r'\bwhat (?:medicines?|medications?|prescriptions?|meds) am i '
      r'(?:currently )?taking\b|'
      r'\bwhat are my (?:medicines?|medications?|prescriptions?|meds)\b|'
      r'\b(my|medication|medicine|dose) history\b',
    ).hasMatch(text);
    final asksForDose = RegExp(
      r'\b(dose|doses|dosage|taken|take|schedule|scheduled)\b|'
      r'\bwhat did i take\b',
    ).hasMatch(text);
    final asksForHistory = RegExp(
      r'\b(history|previous|past|last week|yesterday|what did i take)\b',
    ).hasMatch(text);
    final asksForToday = RegExp(
      r'\b(today|this morning|tonight|this evening)\b',
    ).hasMatch(text);
    final asksForUpcoming = RegExp(r'\b(next|upcoming|when is|when do i)\b')
        .hasMatch(text);

    if (asksForMedication) {
      categories.add(PersonalContextKind.medications);
    }
    if (asksForHistory && !asksForToday && (asksForMedication || asksForDose)) {
      categories
        ..add(PersonalContextKind.medications)
        ..add(PersonalContextKind.doseHistory);
    } else if (asksForToday && asksForDose) {
      categories.add(PersonalContextKind.todayDoses);
    } else if (asksForUpcoming && asksForDose) {
      categories
        ..add(PersonalContextKind.schedules)
        ..add(PersonalContextKind.upcomingDoses);
    } else if (asksForMedication &&
        RegExp(r'\b(schedule|scheduled|when|time)\b').hasMatch(text)) {
      categories.add(PersonalContextKind.schedules);
    }

    return PersonalContextSelection(
      categories: categories,
      profileFields: profileFields,
    );
  }
}

class GeminiEmergencyMatcher {
  static const _terms = [
    r"\b(can't breathe|cannot breathe|trouble breathing|difficulty breathing)\b",
    r'\bchest pain\b',
    r"\b(unconscious|can't wake|cannot wake)\b",
    r'\boverdose\b',
    r'\banaphylax(?:is|tic)\b',
    r'\bsevere allergic reaction\b',
    r'\bstroke symptoms\b',
    r'\bhaving a seizure\b',
    r'\b(may have overdosed|took too many|taken too many|poisoning)\b',
    r'\bheavy bleeding\b',
    r'\bchoking\b',
    r'\bblue lips\b',
    r'\bself harm\b',
    r'\bsuicid(?:e|al)|kill myself\b',
  ];

  static bool isEmergency(String text) => _terms.any(
    (pattern) => RegExp(pattern, caseSensitive: false).hasMatch(text),
  );
}

class PersonalContextSection {
  const PersonalContextSection({
    required this.kind,
    required this.status,
    this.records = const [],
  });

  final PersonalContextKind kind;
  final PersonalContextStatus status;
  final List<Map<String, Object?>> records;

  Map<String, Object?> toJson() => {
    'status': status.name,
    if (status == PersonalContextStatus.available) 'records': records,
  };
}

class PersonalContextSnapshot {
  PersonalContextSnapshot({
    required this.shared,
    required List<PersonalContextSection> sections,
  }) : sections = List.unmodifiable(sections);

  final bool shared;
  final List<PersonalContextSection> sections;

  List<String> get categories => sections
      .where((section) => section.status != PersonalContextStatus.notShared)
      .map((section) => section.kind.name)
      .toList();

  String toPromptJson() {
    final promptSections = sections.toList();
    final content = <String, Object?>{
      'source': 'selected records stored locally on this device',
      'sharingAllowed': shared,
      'sections': {
        for (final section in promptSections)
          section.kind.name: section.toJson(),
      },
    };
    var encoded = jsonEncode(content);
    var truncated = false;
    while (encoded.length > 10000) {
      final index = promptSections.lastIndexWhere(
        (section) => section.records.isNotEmpty,
      );
      if (index < 0) break;
      final section = promptSections[index];
      final shorter = PersonalContextSection(
        kind: section.kind,
        status: section.status,
        records: section.records.take(section.records.length - 1).toList(),
      );
      promptSections[index] = shorter;
      (content['sections']! as Map<String, Object?>)[section.kind.name] =
          shorter.toJson();
      truncated = true;
      encoded = jsonEncode(content);
    }
    if (truncated) {
      content['truncated'] = true;
      encoded = jsonEncode(content);
    }
    return encoded;
  }
}
