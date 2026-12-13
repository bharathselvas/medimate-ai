class PrescriptionIngredient {
  const PrescriptionIngredient({required this.name, this.amount});

  final String name;
  final String? amount;

  factory PrescriptionIngredient.fromJson(Map<String, dynamic> json) =>
      PrescriptionIngredient(
        name: json['name'] as String,
        amount: json['amount'] as String?,
      );

  Map<String, dynamic> toJson() => {'name': name, 'amount': amount};
}

class PrescriptionItem {
  const PrescriptionItem({
    required this.id,
    required this.verificationStatus,
    required this.ambiguousFields,
    required this.userCorrected,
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
    this.medicationId,
    this.scheduleTime,
    this.scheduleDays,
  });

  final int id;
  final String verificationStatus;
  final List<String> ambiguousFields;
  final bool userCorrected;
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
  final int? medicationId;
  final String? scheduleTime;
  final List<String>? scheduleDays;

  factory PrescriptionItem.fromJson(Map<String, dynamic> json) =>
      PrescriptionItem(
        id: json['id'] as int,
        verificationStatus: json['verification_status'] as String,
        ambiguousFields: (json['ambiguous_fields'] as List<dynamic>? ?? [])
            .map((field) => field as String)
            .toList(),
        userCorrected: json['user_corrected'] as bool? ?? false,
        medicineName: json['medicine_name'] as String?,
        brandName: json['brand_name'] as String?,
        genericName: json['generic_name'] as String?,
        activeIngredients: (json['active_ingredients'] as List<dynamic>?)
            ?.map(
              (item) =>
                  PrescriptionIngredient.fromJson(item as Map<String, dynamic>),
            )
            .toList(),
        strength: json['strength'] as String?,
        dosage: json['dosage'] as String?,
        dosageUnit: json['dosage_unit'] as String?,
        dosageForm: json['dosage_form'] as String?,
        route: json['route'] as String?,
        frequency: json['frequency'] as String?,
        durationDays: json['duration_days'] as int?,
        durationText: json['duration_text'] as String?,
        timing: json['timing'] as String?,
        foodInstructions: json['food_instructions'] as String?,
        routeText: json['route_text'] as String?,
        instructions: json['instructions'] as String?,
        sourceText: json['source_text'] as String?,
        extractionConfidence: (json['extraction_confidence'] as num?)
            ?.toDouble(),
        medicationId: json['medication_id'] as int?,
        scheduleTime: json['schedule_time'] as String?,
        scheduleDays: (json['schedule_days'] as List<dynamic>?)
            ?.map((day) => day as String)
            .toList(),
      );
}

class PrescriptionRecord {
  const PrescriptionRecord({
    required this.id,
    required this.status,
    required this.extractionStatus,
    required this.items,
    this.originalFilename,
    this.imagePath,
    this.imageAvailable = false,
    this.extractedText,
    this.uploadedAt,
    this.processedAt,
    this.updatedAt,
    this.archivedAt,
    this.doctorName,
    this.prescriptionDate,
    this.healthcareFacility,
    this.notes,
    this.ambiguousFields = const [],
  });

  final int id;
  final String status;
  final String extractionStatus;
  final List<PrescriptionItem> items;
  final String? originalFilename;
  final String? imagePath;
  final bool imageAvailable;
  final String? extractedText;
  final DateTime? uploadedAt;
  final DateTime? processedAt;
  final DateTime? updatedAt;
  final DateTime? archivedAt;
  final String? doctorName;
  final DateTime? prescriptionDate;
  final String? healthcareFacility;
  final String? notes;
  final List<String> ambiguousFields;
}

class PrescriptionSummary {
  const PrescriptionSummary({
    required this.id,
    required this.originalFilename,
    required this.status,
    required this.extractionStatus,
    required this.uploadedAt,
    required this.itemCount,
    this.processedAt,
    this.archivedAt,
  });

  final int id;
  final String originalFilename;
  final String status;
  final String extractionStatus;
  final DateTime uploadedAt;
  final DateTime? processedAt;
  final DateTime? archivedAt;
  final int itemCount;
}
