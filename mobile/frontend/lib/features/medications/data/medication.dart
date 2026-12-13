class Medication {
  const Medication({
    required this.id,
    required this.name,
    required this.status,
    this.genericName,
    this.activeIngredients,
    this.strength,
    this.dosage,
    this.dosageUnit,
    this.dosageForm,
    this.frequency,
    this.route,
    this.instructions = '',
    this.startDate,
    this.endDate,
    this.createdAt,
    this.updatedAt,
    this.discontinuedAt,
  });

  final int id;
  final String name;
  final String status;
  final String? genericName;
  final List<Map<String, dynamic>>? activeIngredients;
  final String? strength;
  final String? dosage;
  final String? dosageUnit;
  final String? dosageForm;
  final String? frequency;
  final String? route;
  final String instructions;
  final DateTime? startDate;
  final DateTime? endDate;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? discontinuedAt;

  factory Medication.fromJson(Map<String, dynamic> json) {
    final ingredientData = json['active_ingredients'];
    return Medication(
      id: json['id'] as int,
      name: json['medicine_name'] as String,
      status: json['status'] as String,
      genericName: json['generic_name'] as String?,
      activeIngredients: ingredientData is List
          ? ingredientData
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList()
          : null,
      strength: json['strength'] as String?,
      dosage: json['dosage']?.toString(),
      dosageUnit: json['dosage_unit'] as String?,
      dosageForm: json['dosage_form'] as String?,
      frequency: json['frequency'] as String?,
      route: json['route'] as String?,
      instructions: json['instructions'] as String? ?? '',
      startDate: _date(json['start_date']),
      endDate: _date(json['end_date']),
      createdAt: _dateTime(json['created_at']),
      updatedAt: _dateTime(json['updated_at']),
      discontinuedAt: _dateTime(json['discontinued_at']),
    );
  }

  static DateTime? _date(Object? value) {
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse(value);
  }

  static DateTime? _dateTime(Object? value) => _date(value);
}
