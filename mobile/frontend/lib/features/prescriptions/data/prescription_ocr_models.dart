import 'dart:convert';

import 'prescription_models.dart';
import 'prescription_ocr_errors.dart';

const _metadataFields = {
  'doctor_name',
  'prescription_date',
  'healthcare_facility',
};
const _medicineFields = {
  'medicine_name',
  'brand_name',
  'generic_name',
  'active_ingredients',
  'strength',
  'dosage',
  'dosage_unit',
  'dosage_form',
  'route',
  'frequency',
  'duration_days',
  'duration_text',
  'timing',
  'food_instructions',
  'route_text',
  'instructions',
  'source_text',
  'extraction_confidence',
};
const _allowedRoutes = {'oral', 'topical', 'inhalation', 'injection', 'other'};

class PrescriptionExtraction {
  const PrescriptionExtraction({
    required this.rawText,
    required this.medicines,
    this.doctorName,
    this.prescriptionDate,
    this.healthcareFacility,
    this.ambiguousFields = const [],
  });

  final String rawText;
  final String? doctorName;
  final DateTime? prescriptionDate;
  final String? healthcareFacility;
  final List<String> ambiguousFields;
  final List<PrescriptionMedicineExtraction> medicines;

  factory PrescriptionExtraction.parseGeminiText(String text) {
    try {
      final decoded = jsonDecode(_extractJson(text));
      final root = _object(decoded, 'response');
      final rawTextValue = root['raw_text'];
      if (rawTextValue != null && rawTextValue is! String) {
        _invalid('The extracted prescription text must be text.');
      }
      final rawText = (rawTextValue as String?)?.trim() ?? '';
      if (rawText.length > 20000) {
        _invalid('The extracted prescription text is too long.');
      }
      final ambiguousFields = _knownStringList(
        root['ambiguous_fields'],
        allowedValues: _metadataFields,
      );
      final metadataAmbiguities = ambiguousFields.toSet();
      final doctorName = _optionalText(
        root,
        'doctor_name',
        maximum: 200,
        ambiguousFields: metadataAmbiguities,
      );
      final dateText = _optionalText(
        root,
        'prescription_date',
        maximum: 10,
        ambiguousFields: metadataAmbiguities,
      );
      final prescriptionDate = _strictDate(dateText);
      if (dateText != null && prescriptionDate == null) {
        metadataAmbiguities.add('prescription_date');
      }
      final healthcareFacility = _optionalText(
        root,
        'healthcare_facility',
        maximum: 200,
        ambiguousFields: metadataAmbiguities,
      );
      final medicinesValue = root['medicines'] ?? const <Object>[];
      if (medicinesValue is! List || medicinesValue.length > 100) {
        _invalid('The extracted medicine list is invalid.');
      }
      final medicines = medicinesValue
          .map(PrescriptionMedicineExtraction._fromValue)
          .toList();
      return PrescriptionExtraction(
        rawText: rawText,
        doctorName: metadataAmbiguities.contains('doctor_name')
            ? null
            : doctorName,
        prescriptionDate: metadataAmbiguities.contains('prescription_date')
            ? null
            : prescriptionDate,
        healthcareFacility: metadataAmbiguities.contains('healthcare_facility')
            ? null
            : healthcareFacility,
        ambiguousFields: metadataAmbiguities.toList()..sort(),
        medicines: medicines,
      );
    } on PrescriptionOcrException {
      rethrow;
    } on FormatException {
      _invalid('Gemini returned malformed prescription data. Retry OCR.');
    } on TypeError {
      _invalid('Gemini returned prescription data in an unexpected format.');
    } on ArgumentError {
      _invalid('Gemini returned prescription data in an unexpected format.');
    }
  }
}

class PrescriptionMedicineExtraction {
  const PrescriptionMedicineExtraction({
    this.medicineName,
    this.brandName,
    this.genericName,
    this.activeIngredients,
    this.strength,
    this.dosage,
    this.dosageUnit,
    this.dosageForm,
    this.route,
    this.frequency,
    this.durationDays,
    this.durationText,
    this.timing,
    this.foodInstructions,
    this.routeText,
    this.instructions,
    this.sourceText,
    this.extractionConfidence,
    this.ambiguousFields = const [],
  });

  final String? medicineName;
  final String? brandName;
  final String? genericName;
  final List<PrescriptionIngredient>? activeIngredients;
  final String? strength;
  final String? dosage;
  final String? dosageUnit;
  final String? dosageForm;
  final String? route;
  final String? frequency;
  final int? durationDays;
  final String? durationText;
  final String? timing;
  final String? foodInstructions;
  final String? routeText;
  final String? instructions;
  final String? sourceText;
  final double? extractionConfidence;
  final List<String> ambiguousFields;

  Map<String, Object?> toDatabaseValues() => {
    'medicine_name': medicineName,
    'brand_name': brandName,
    'generic_name': genericName,
    'active_ingredients': activeIngredients
        ?.map((ingredient) => ingredient.toJson())
        .toList(),
    'strength': strength,
    'dosage': dosage,
    'dosage_unit': dosageUnit,
    'dosage_form': dosageForm,
    'route': route,
    'frequency': frequency,
    'duration_days': durationDays,
    'duration_text': durationText,
    'timing': timing,
    'food_instructions': foodInstructions,
    'route_text': routeText,
    'instructions': instructions,
    'source_text': sourceText,
    'extraction_confidence': extractionConfidence,
    'ambiguous_fields': ambiguousFields,
    'verification_status': 'needs_review',
  };

  factory PrescriptionMedicineExtraction._fromValue(Object? value) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      return PrescriptionMedicineExtraction(
        sourceText: value is String ? value : jsonEncode(value),
        ambiguousFields: const ['medicine_name', 'source_text'],
      );
    }
    final json = Map<String, dynamic>.from(value);
    final ambiguous = _knownStringList(
      json['ambiguous_fields'],
      allowedValues: {..._medicineFields}..remove('extraction_confidence'),
    ).toSet();
    String? text(String field, int maximum) => _optionalText(
      json,
      field,
      maximum: maximum,
      ambiguousFields: ambiguous,
    );
    String? field(String key, int maximum) {
      final value = text(key, maximum);
      return ambiguous.contains(key) ? null : value;
    }

    final medicineName = field('medicine_name', 200);
    if (medicineName == null) ambiguous.add('medicine_name');
    final ingredients = ambiguous.contains('active_ingredients')
        ? null
        : _ingredients(json['active_ingredients'], ambiguous);
    final durationValue = json['duration_days'];
    int? duration;
    if (durationValue != null) {
      if (durationValue is int && durationValue >= 1 && durationValue <= 3650) {
        duration = durationValue;
      } else {
        ambiguous.add('duration_days');
      }
    }
    final confidenceValue = json['extraction_confidence'];
    final confidence =
        confidenceValue is num &&
            confidenceValue.isFinite &&
            confidenceValue >= 0 &&
            confidenceValue <= 1
        ? confidenceValue.toDouble()
        : null;
    var route = field('route', 100)?.toLowerCase();
    var routeText = field('route_text', 100);
    if (route != null && !_allowedRoutes.contains(route)) {
      routeText ??= route;
      route = null;
      ambiguous.add('route');
    }
    return PrescriptionMedicineExtraction(
      medicineName: ambiguous.contains('medicine_name') ? null : medicineName,
      brandName: field('brand_name', 200),
      genericName: field('generic_name', 200),
      activeIngredients: ambiguous.contains('active_ingredients')
          ? null
          : ingredients,
      strength: field('strength', 100),
      dosage: field('dosage', 200),
      dosageUnit: field('dosage_unit', 100),
      dosageForm: field('dosage_form', 100),
      route: ambiguous.contains('route') ? null : route,
      frequency: field('frequency', 200),
      durationDays: ambiguous.contains('duration_days') ? null : duration,
      durationText: field('duration_text', 200),
      timing: field('timing', 500),
      foodInstructions: field('food_instructions', 500),
      routeText: routeText,
      instructions: field('instructions', 5000),
      sourceText: field('source_text', 2000),
      extractionConfidence: confidence,
      ambiguousFields: ambiguous.toList()..sort(),
    );
  }
}

Map<String, dynamic> _object(Object? value, String label) {
  if (value is! Map || value.keys.any((key) => key is! String)) {
    _invalid('The extracted $label must be a JSON object.');
  }
  return Map<String, dynamic>.from(value);
}

String? _optionalText(
  Map<String, dynamic> object,
  String key, {
  required int maximum,
  required Set<String> ambiguousFields,
}) {
  final value = object[key];
  if (value == null) return null;
  if (value is! String || value.trim().length > maximum) {
    ambiguousFields.add(key);
    return null;
  }
  final normalized = value.trim();
  return normalized.isEmpty ? null : normalized;
}

List<String> _knownStringList(
  Object? value, {
  required Set<String> allowedValues,
}) {
  if (value == null) return const [];
  if (value is! List) return allowedValues.toList()..sort();
  return value
      .whereType<String>()
      .where(allowedValues.contains)
      .toSet()
      .toList();
}

List<PrescriptionIngredient>? _ingredients(
  Object? value,
  Set<String> ambiguousFields,
) {
  if (value == null) return null;
  if (value is! List || value.length > 20) {
    ambiguousFields.add('active_ingredients');
    return null;
  }
  final ingredients = <PrescriptionIngredient>[];
  for (final ingredient in value) {
    if (ingredient is! Map || ingredient.keys.any((key) => key is! String)) {
      ambiguousFields.add('active_ingredients');
      continue;
    }
    final object = Map<String, dynamic>.from(ingredient);
    final name = _optionalText(
      object,
      'name',
      maximum: 200,
      ambiguousFields: ambiguousFields,
    );
    final amount = _optionalText(
      object,
      'amount',
      maximum: 100,
      ambiguousFields: ambiguousFields,
    );
    if (name == null) {
      ambiguousFields.add('active_ingredients');
      continue;
    }
    ingredients.add(PrescriptionIngredient(name: name, amount: amount));
  }
  return ingredients.isEmpty ? null : ingredients;
}

DateTime? _strictDate(String? value) {
  if (value == null) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return null;
  final date = DateTime(
    int.parse(match[1]!),
    int.parse(match[2]!),
    int.parse(match[3]!),
  );
  final normalized =
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
  if (normalized != value) {
    return null;
  }
  return date;
}

String _extractJson(String text) {
  final trimmed = text.trim();
  final fenced = RegExp(
    r'^```(?:json)?\s*([\s\S]*?)\s*```$',
    caseSensitive: false,
  ).firstMatch(trimmed);
  final source = fenced?.group(1) ?? trimmed;
  final start = source.indexOf('{');
  if (start < 0) {
    _invalid('Gemini did not return structured prescription JSON.');
  }
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var index = start; index < source.length; index++) {
    final character = source[index];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (character == r'\') {
        escaped = true;
      } else if (character == '"') {
        inString = false;
      }
      continue;
    }
    if (character == '"') {
      inString = true;
    } else if (character == '{') {
      depth++;
    } else if (character == '}') {
      depth--;
      if (depth == 0) return source.substring(start, index + 1);
    }
  }
  _invalid('Gemini returned incomplete prescription JSON.');
}

Never _invalid(String message) => throw PrescriptionOcrException(
  PrescriptionOcrError.invalidResponse,
  message,
);
