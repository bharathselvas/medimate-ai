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
  final String? notes;
  final DateTime? createdAt;
  final DateTime? updatedAt;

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
    notes: json['notes'] as String?,
    createdAt: _parseDateTime(json['created_at']),
    updatedAt: _parseDateTime(json['updated_at']),
  );
}

DateTime? _parseDateTime(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
