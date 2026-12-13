import '../../home/data/dose_event.dart';
import 'medication.dart';

class MedicationSchedule {
  const MedicationSchedule({
    required this.id,
    required this.medicationId,
    required this.scheduledTime,
    required this.doseQuantity,
    required this.doseUnit,
    required this.recurrenceDays,
    required this.startDate,
    required this.isActive,
    this.endDate,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int medicationId;
  final String scheduledTime;
  final String doseQuantity;
  final String doseUnit;
  final List<String> recurrenceDays;
  final DateTime startDate;
  final DateTime? endDate;
  final bool isActive;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory MedicationSchedule.fromJson(Map<String, dynamic> json) =>
      MedicationSchedule(
        id: json['id'] as int,
        medicationId: json['medication_id'] as int,
        scheduledTime: json['scheduled_time'] as String,
        doseQuantity: json['dose_quantity'].toString(),
        doseUnit: json['dose_unit'] as String,
        recurrenceDays: (json['recurrence_days'] as List<dynamic>)
            .cast<String>(),
        startDate: DateTime.parse(json['start_date'] as String),
        endDate: _parseDate(json['end_date']),
        isActive: json['is_active'] as bool,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

class MedicationStock {
  const MedicationStock({
    required this.medicationId,
    required this.medicineName,
    required this.stockStatus,
    this.currentQuantity,
    this.quantityUnit,
    this.lowStockThreshold,
    this.estimatedDaysRemaining,
    this.estimatedRunOutDate,
  });

  final int medicationId;
  final String medicineName;
  final String stockStatus;
  final String? currentQuantity;
  final String? quantityUnit;
  final String? lowStockThreshold;
  final String? estimatedDaysRemaining;
  final DateTime? estimatedRunOutDate;

  factory MedicationStock.fromJson(Map<String, dynamic> json) =>
      MedicationStock(
        medicationId: json['medication_id'] as int,
        medicineName: json['medicine_name'] as String,
        stockStatus: json['stock_status'] as String,
        currentQuantity: _decimal(json['current_quantity']),
        quantityUnit: json['quantity_unit'] as String?,
        lowStockThreshold: _decimal(json['low_stock_threshold']),
        estimatedDaysRemaining: _decimal(json['estimated_days_remaining']),
        estimatedRunOutDate: _parseDate(json['estimated_run_out_date']),
      );
}

class MedicationStockTransaction {
  const MedicationStockTransaction({
    required this.id,
    required this.transactionType,
    required this.quantity,
    required this.createdAt,
    this.medicationId,
    this.quantityUnit,
    this.reason,
    this.doseEventId,
    this.reversalOfId,
  });

  final int id;
  final String transactionType;
  final String quantity;
  final DateTime createdAt;
  final int? medicationId;
  final String? quantityUnit;
  final String? reason;
  final int? doseEventId;
  final int? reversalOfId;

  factory MedicationStockTransaction.fromJson(Map<String, dynamic> json) =>
      MedicationStockTransaction(
        id: json['id'] as int,
        transactionType: json['transaction_type'] as String,
        quantity: json['quantity'].toString(),
        quantityUnit: json['quantity_unit'] as String?,
        reason: json['reason'] as String?,
        medicationId: json['medication_id'] as int?,
        doseEventId: json['dose_event_id'] as int?,
        reversalOfId: json['reversal_of_id'] as int?,
        createdAt: DateTime.parse(json['created_at'] as String),
      );
}

class MedicationIngredientIdentity {
  const MedicationIngredientIdentity({
    required this.providerIdentifier,
    required this.canonicalName,
    required this.termType,
  });

  final String providerIdentifier;
  final String canonicalName;
  final String termType;

  factory MedicationIngredientIdentity.fromJson(Map<String, dynamic> json) =>
      MedicationIngredientIdentity(
        providerIdentifier: json['provider_identifier'] as String,
        canonicalName: json['canonical_name'] as String,
        termType: json['term_type'] as String,
      );

  Map<String, dynamic> toJson() => {
    'provider_identifier': providerIdentifier,
    'canonical_name': canonicalName,
    'term_type': termType,
  };

  Map<String, dynamic> toVerifiedIngredientJson({
    required String providerKey,
    required String sourceUrl,
    String? providerVersion,
  }) => {
    'name': canonicalName,
    'provider_identifier': providerIdentifier,
    'provider_key': providerKey,
    'term_type': termType,
    'source_url': sourceUrl,
    'provider_version': ?providerVersion,
  };
}

class MedicationIdentity {
  const MedicationIdentity({
    required this.providerKey,
    required this.providerIdentifier,
    required this.canonicalName,
    required this.termType,
    required this.sourceUrl,
    required this.ingredients,
    this.brandName,
    this.genericName,
    this.strength,
    this.dosageForm,
    this.route,
    this.providerVersion,
  });

  final String providerKey;
  final String providerIdentifier;
  final String canonicalName;
  final String termType;
  final String? brandName;
  final String? genericName;
  final String? strength;
  final String? dosageForm;
  final String? route;
  final String sourceUrl;
  final String? providerVersion;
  final List<MedicationIngredientIdentity> ingredients;

  factory MedicationIdentity.fromJson(Map<String, dynamic> json) =>
      MedicationIdentity(
        providerKey: json['provider_key'] as String,
        providerIdentifier: json['provider_identifier'] as String,
        canonicalName: json['canonical_name'] as String,
        termType: json['term_type'] as String,
        brandName: json['brand_name'] as String?,
        genericName: json['generic_name'] as String?,
        strength: json['strength'] as String?,
        dosageForm: json['dosage_form'] as String?,
        route: json['route'] as String?,
        sourceUrl: json['source_url'] as String,
        providerVersion: json['provider_version'] as String?,
        ingredients: _parseList(
          json['ingredients'],
          MedicationIngredientIdentity.fromJson,
        ),
      );

  Map<String, dynamic> toJson() => {
    'provider_key': providerKey,
    'provider_identifier': providerIdentifier,
    'canonical_name': canonicalName,
    'term_type': termType,
    'brand_name': brandName,
    'generic_name': genericName,
    'strength': strength,
    'dosage_form': dosageForm,
    'route': route,
    'source_url': sourceUrl,
    'provider_version': providerVersion,
    'ingredients': ingredients.map((item) => item.toJson()).toList(),
  };

  List<Map<String, dynamic>> get verifiedIngredientRecords => ingredients
      .map(
        (ingredient) => ingredient.toVerifiedIngredientJson(
          providerKey: providerKey,
          sourceUrl: sourceUrl,
          providerVersion: providerVersion,
        ),
      )
      .toList();
}

class MedicationIdentityResult {
  const MedicationIdentityResult({
    required this.originalMedicineName,
    required this.status,
    required this.message,
    required this.candidates,
    this.identity,
    this.providerVersion,
    this.reasonCode,
    this.resolvedAt,
  });

  final String originalMedicineName;
  final String status;
  final String message;
  final MedicationIdentity? identity;
  final List<MedicationIdentity> candidates;
  final String? providerVersion;
  final String? reasonCode;
  final DateTime? resolvedAt;

  factory MedicationIdentityResult.fromJson(Map<String, dynamic> json) =>
      MedicationIdentityResult(
        originalMedicineName: json['original_medicine_name'] as String,
        status: json['status'] as String,
        message: json['message'] as String,
        identity: json['identity'] is Map<String, dynamic>
            ? MedicationIdentity.fromJson(
                json['identity'] as Map<String, dynamic>,
              )
            : null,
        candidates: _parseList(json['candidates'], MedicationIdentity.fromJson),
        providerVersion: json['provider_version'] as String?,
        reasonCode: json['reason_code'] as String?,
        resolvedAt: _parseDateTime(json['resolved_at']),
      );

  Map<String, dynamic> toJson() => {
    'original_medicine_name': originalMedicineName,
    'status': status,
    'message': message,
    'identity': identity?.toJson(),
    'candidates': candidates.map((candidate) => candidate.toJson()).toList(),
    'provider_version': providerVersion,
    'reason_code': reasonCode,
    'resolved_at': resolvedAt?.toUtc().toIso8601String(),
  };

  factory MedicationIdentityResult.notAttempted(String originalMedicineName) =>
      MedicationIdentityResult(
        originalMedicineName: originalMedicineName,
        status: 'not_attempted',
        message: 'Medication identity has not been checked.',
        candidates: const [],
      );
}

class MedicationDetails {
  const MedicationDetails({
    required this.medication,
    required this.schedules,
    required this.doseEvents,
    required this.stock,
    required this.stockTransactions,
    required this.identity,
    this.relatedFeaturesAvailable = false,
  });

  final Medication medication;
  final List<MedicationSchedule> schedules;
  final List<DoseEvent> doseEvents;
  final MedicationStock stock;
  final List<MedicationStockTransaction> stockTransactions;
  final MedicationIdentityResult identity;
  final bool relatedFeaturesAvailable;

  MedicationDetails copyWith({
    List<MedicationSchedule>? schedules,
    List<DoseEvent>? doseEvents,
    MedicationStock? stock,
    List<MedicationStockTransaction>? stockTransactions,
    MedicationIdentityResult? identity,
    bool? relatedFeaturesAvailable,
  }) => MedicationDetails(
    medication: medication,
    schedules: schedules ?? this.schedules,
    doseEvents: doseEvents ?? this.doseEvents,
    stock: stock ?? this.stock,
    stockTransactions: stockTransactions ?? this.stockTransactions,
    identity: identity ?? this.identity,
    relatedFeaturesAvailable:
        relatedFeaturesAvailable ?? this.relatedFeaturesAvailable,
  );
}

String? _decimal(Object? value) => value?.toString();

DateTime? _parseDate(Object? value) {
  if (value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value);
}

DateTime? _parseDateTime(Object? value) => _parseDate(value);

List<T> _parseList<T>(Object? value, T Function(Map<String, dynamic>) parse) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => parse(Map<String, dynamic>.from(item)))
      .toList();
}
