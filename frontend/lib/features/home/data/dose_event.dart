class DoseEvent {
  const DoseEvent({
    required this.id,
    required this.medicationName,
    required this.scheduledAt,
    required this.scheduledTime,
    required this.timezone,
    required this.quantity,
    required this.unit,
    required this.status,
    this.medicationId,
    this.scheduleId,
    this.actualTakenAt,
    this.cancelledAt,
    this.inventoryIssueCode,
    this.isOverdue = false,
    this.notes,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int? medicationId;
  final int? scheduleId;
  final String medicationName;
  final DateTime scheduledAt;
  final String scheduledTime;
  final String timezone;
  final String quantity;
  final String unit;
  final String status;
  final DateTime? actualTakenAt;
  final DateTime? cancelledAt;
  final String? inventoryIssueCode;
  final bool isOverdue;
  final String? notes;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String? get inventoryIssueMessage => switch (inventoryIssueCode) {
    'missingStockUnit' =>
      'Dose recorded. Set a stock unit to enable inventory deduction.',
    'unitConflict' || 'doseUnitConflict' =>
      'Dose recorded. The scheduled dose unit does not match your stock unit.',
    'insufficientStock' =>
      'Dose recorded. Update the stock balance; no stock was deducted.',
    'inventory_update_failed' =>
      'Dose recorded. Inventory could not be updated; review the stock ledger.',
    _ =>
      inventoryIssueCode == null
          ? null
          : 'Dose recorded. Review inventory settings and stock history.',
  };

  factory DoseEvent.fromJson(Map<String, dynamic> json) => DoseEvent(
    id: json['id'] as int,
    medicationId: json['medication_id'] as int?,
    scheduleId: json['schedule_id'] as int?,
    medicationName: json['medicine_name'] as String,
    scheduledAt: DateTime.parse(json['scheduled_at'] as String),
    scheduledTime: json['scheduled_time'] as String,
    timezone: json['timezone'] as String,
    quantity: json['dose_quantity'].toString(),
    unit: json['dose_unit'] as String,
    status: json['status'] as String,
    actualTakenAt: _parseDateTime(json['actual_taken_at']),
    cancelledAt: _parseDateTime(json['cancelled_at']),
    inventoryIssueCode: json['inventory_issue_code'] as String?,
    isOverdue: json['is_overdue'] == true,
    notes: json['notes'] as String?,
    createdAt: _parseDateTime(json['created_at']),
    updatedAt: _parseDateTime(json['updated_at']),
  );

  DoseEvent copyWith({
    String? inventoryIssueCode,
    bool clearInventoryIssue = false,
  }) => DoseEvent(
    id: id,
    medicationId: medicationId,
    scheduleId: scheduleId,
    medicationName: medicationName,
    scheduledAt: scheduledAt,
    scheduledTime: scheduledTime,
    timezone: timezone,
    quantity: quantity,
    unit: unit,
    status: status,
    actualTakenAt: actualTakenAt,
    cancelledAt: cancelledAt,
    inventoryIssueCode: clearInventoryIssue
        ? null
        : inventoryIssueCode ?? this.inventoryIssueCode,
    isOverdue: isOverdue,
    notes: notes,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

DateTime? _parseDateTime(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
