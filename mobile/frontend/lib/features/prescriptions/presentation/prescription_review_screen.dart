import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../../medications/providers.dart';
import '../../safety/providers.dart';
import '../data/prescription_errors.dart';
import '../data/prescription_models.dart';
import 'prescription_ocr_consent.dart';
import '../providers.dart';

const _reviewFields = <String, String>{
  'medicine_name': 'Medicine name',
  'brand_name': 'Brand name',
  'generic_name': 'Generic name',
  'active_ingredients': 'Active ingredients',
  'strength': 'Strength',
  'dosage': 'Dosage',
  'dosage_unit': 'Dosage unit',
  'dosage_form': 'Dosage form',
  'frequency': 'Frequency',
  'duration_days': 'Duration (days)',
  'duration_text': 'Duration as written',
  'route': 'Route',
  'route_text': 'Route as written',
  'timing': 'Timing as written',
  'food_instructions': 'Food instructions',
  'instructions': 'Instructions',
  'source_text': 'Medicine text from image',
};

const _primaryReviewFieldKeys = {
  'medicine_name',
  'brand_name',
  'generic_name',
  'strength',
  'dosage',
  'dosage_unit',
  'dosage_form',
};

const _uncertaintyLabels = <String, String>{..._reviewFields};

class PrescriptionReviewScreen extends ConsumerStatefulWidget {
  const PrescriptionReviewScreen({required this.prescriptionId, super.key});

  final int prescriptionId;

  @override
  ConsumerState<PrescriptionReviewScreen> createState() =>
      _PrescriptionReviewScreenState();
}

class _PrescriptionReviewScreenState
    extends ConsumerState<PrescriptionReviewScreen> {
  bool _confirming = false;
  bool _extracting = false;
  final Map<int, PrescriptionItem> _updatedItems = {};

  Future<void> _addItem() async {
    try {
      await ref
          .read(prescriptionRepositoryProvider)
          .addItem(widget.prescriptionId);
      ref
        ..invalidate(prescriptionDetailsProvider(widget.prescriptionId))
        ..invalidate(prescriptionHistoryProvider);
    } on Exception catch (error) {
      if (mounted) _showMessage(prescriptionErrorMessage(error), error: true);
    }
  }

  Future<void> _toggleArchive(PrescriptionRecord record) async {
    final repository = ref.read(prescriptionRepositoryProvider);
    try {
      if (record.archivedAt == null) {
        await repository.archive(record.id);
      } else {
        await repository.restore(record.id);
      }
      ref
        ..invalidate(prescriptionDetailsProvider(widget.prescriptionId))
        ..invalidate(prescriptionHistoryProvider);
      if (mounted) {
        _showMessage(
          record.archivedAt == null
              ? 'Prescription archived.'
              : 'Prescription restored.',
        );
      }
    } on Exception catch (error) {
      if (mounted) _showMessage(prescriptionErrorMessage(error), error: true);
    }
  }

  Future<void> _deletePrescription(PrescriptionRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete saved prescription?'),
        content: const Text(
          'This removes the saved image and review data. Confirmed medicine records stay saved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete prescription'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(prescriptionRepositoryProvider).delete(record.id);
      ref.invalidate(prescriptionHistoryProvider);
      if (mounted) context.go('/prescriptions');
    } on Exception catch (error) {
      if (mounted) _showMessage(prescriptionErrorMessage(error), error: true);
    }
  }

  Future<void> _saveMetadata({
    required String? doctorName,
    required String? healthcareFacility,
    required DateTime? prescriptionDate,
    required String? notes,
  }) async {
    try {
      await ref
          .read(prescriptionRepositoryProvider)
          .updateMetadata(
            widget.prescriptionId,
            doctorName: doctorName,
            healthcareFacility: healthcareFacility,
            prescriptionDate: prescriptionDate,
            notes: notes,
          );
      ref
        ..invalidate(prescriptionDetailsProvider(widget.prescriptionId))
        ..invalidate(prescriptionHistoryProvider);
      if (mounted) _showMessage('Prescription details saved locally.');
    } on Exception catch (error) {
      if (mounted) _showMessage(prescriptionErrorMessage(error), error: true);
    }
  }

  Future<void> _retryOcr(PrescriptionRecord record) async {
    if (_extracting) return;
    final imagePath = record.imagePath;
    if (!record.imageAvailable || imagePath == null) {
      _showMessage(
        'The local prescription image is missing. Save a new image to run OCR.',
        error: true,
      );
      return;
    }
    if (!await confirmPrescriptionImageSharing(context) || !mounted) return;
    final repository = ref.read(prescriptionRepositoryProvider);
    final ocrService = ref.read(prescriptionOcrServiceProvider);
    setState(() => _extracting = true);
    var started = false;
    try {
      await repository.beginExtraction(record.id);
      started = true;
      final bytes = await repository.readImage(record.id);
      final extraction = await ocrService.extract(bytes);
      await repository.saveExtractionResult(record.id, extraction);
      if (mounted) {
        ref
          ..invalidate(prescriptionDetailsProvider(record.id))
          ..invalidate(prescriptionHistoryProvider);
        _showMessage(
          'OCR results saved. Review every field before confirming.',
        );
      }
    } on Exception catch (error) {
      if (started) await repository.markExtractionFailed(record.id);
      if (mounted) {
        _showMessage(
          prescriptionErrorMessage(error),
          error: true,
          settings: needsGeminiKey(error),
        );
      }
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  Future<void> _confirm(PrescriptionRecord record) async {
    if (_confirming) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm reviewed medicines?'),
        content: const Text(
          'This creates medicine records from verified items. It does not validate the prescription; ask a clinician if unsure.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            key: const Key('confirm-prescription-dialog'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm medicines'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _confirming = true);
    try {
      final result = await ref
          .read(prescriptionRepositoryProvider)
          .confirm(widget.prescriptionId);
      ref
        ..invalidate(medicationsProvider)
        ..invalidate(lowStockProvider)
        ..invalidate(safetyAssessmentProvider);
      ref.invalidate(prescriptionHistoryProvider);
      if (!mounted) return;
      _showMessage('Prescription #${result.id} confirmed locally.');
      context.go('/medicines');
    } on Exception catch (error) {
      if (mounted) {
        _showMessage(prescriptionErrorMessage(error), error: true);
      }
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  void _showMessage(
    String message, {
    bool error = false,
    bool settings = false,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
        persist: false,
        action: settings
            ? SnackBarAction(
                label: 'Open Settings',
                textColor: Theme.of(context).colorScheme.onError,
                onPressed: () => context.push('/settings'),
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final recordValue = ref.watch(
      prescriptionDetailsProvider(widget.prescriptionId),
    );
    Widget? footer;
    recordValue.whenData((record) => footer = _confirmationFooter(record));
    return Scaffold(
      appBar: AppBar(title: const Text('Review prescription')),
      bottomNavigationBar: footer,
      body: recordValue.when(
        loading: () => const LoadingView(label: 'Loading prescription'),
        error: (error, _) => ErrorView(
          message: prescriptionErrorMessage(error),
          onRetry: () => ref.invalidate(
            prescriptionDetailsProvider(widget.prescriptionId),
          ),
        ),
        data: (record) => _buildRecord(record),
      ),
    );
  }

  Widget _buildRecord(PrescriptionRecord record) {
    final editable =
        record.status != 'confirmed' &&
        record.status != 'rejected' &&
        record.archivedAt == null;
    final items = record.items
        .map((item) => _updatedItems[item.id] ?? item)
        .toList();
    final canRetryOcr =
        record.extractionStatus != 'completed' &&
        record.archivedAt == null &&
        record.items.every(_hasNoMedicineDetails);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.originalFilename ?? 'Prescription #${record.id}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${_ocrStatusLabel(record.extractionStatus)} · '
                      '${_label(record.status)} · '
                      '${items.length} '
                      '${items.length == 1 ? 'medicine item' : 'medicine items'}',
                    ),
                    if (record.doctorName != null ||
                        record.healthcareFacility != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          [
                            record.doctorName,
                            record.healthcareFacility,
                          ].whereType<String>().join(' · '),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      record.extractionStatus == 'completed'
                          ? 'AI-extracted and unverified. Check every field against the image.'
                          : 'Enter details manually if OCR is unavailable. Review every medicine before confirming.',
                    ),
                    const SizedBox(height: 12),
                    if (record.imageAvailable && record.imagePath != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(
                          File(record.imagePath!),
                          fit: BoxFit.contain,
                          height: 280,
                          errorBuilder: (context, error, stackTrace) =>
                              const _MissingImage(),
                        ),
                      )
                    else
                      const _MissingImage(),
                  ],
                ),
              ),
            ),
            _PrescriptionMetadataEditor(
              key: ValueKey(record.updatedAt),
              record: record,
              editable: editable,
              onSave: _saveMetadata,
            ),
            if (record.extractedText?.trim().isNotEmpty == true)
              Card(
                child: ExpansionTile(
                  title: const Text('Visible text transcription (unverified)'),
                  childrenPadding: const EdgeInsets.all(16),
                  children: [SelectableText(record.extractedText!)],
                ),
              ),
            if (items.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No medicines extracted. Check the image or add details manually.',
                  ),
                ),
              ),
            if (canRetryOcr)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton.icon(
                  key: const Key('retry-prescription-ocr'),
                  onPressed: _extracting ? null : () => _retryOcr(record),
                  icon: _extracting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.document_scanner_outlined),
                  label: Text(
                    _extracting
                        ? 'Reading prescription…'
                        : record.extractionStatus == 'not_started'
                        ? 'Run OCR'
                        : 'Retry OCR',
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _toggleArchive(record),
                icon: Icon(
                  record.archivedAt == null
                      ? Icons.archive_outlined
                      : Icons.unarchive_outlined,
                ),
                label: Text(
                  record.archivedAt == null
                      ? 'Archive prescription'
                      : 'Restore prescription',
                ),
              ),
            ),
            if (record.items.every((item) => item.medicationId == null))
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('delete-prescription'),
                  onPressed: () => _deletePrescription(record),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(
                    'Delete prescription',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            if (editable)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const Key('add-prescription-medicine'),
                  onPressed: _addItem,
                  icon: const Icon(Icons.add),
                  label: const Text('Add another medicine'),
                ),
              ),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _PrescriptionItemReviewCard(
                  key: ValueKey(item.id),
                  item: item,
                  editable: editable,
                  onSave: (values) => _saveItem(item.id, values),
                  onError: (message) => _showMessage(message, error: true),
                ),
              ),
            if (record.status == 'confirmed')
              Card(
                color: Theme.of(context).colorScheme.tertiaryContainer,
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Confirmed. Manage these medicines from My Medicines.',
                  ),
                ),
              ),
            if (record.status == 'rejected')
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Rejected. No medicines were created.'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget? _confirmationFooter(PrescriptionRecord record) {
    if ((record.status != 'pending_review' && record.status != 'reviewed') ||
        record.archivedAt != null) {
      return null;
    }
    final items = record.items
        .map((item) => _updatedItems[item.id] ?? item)
        .toList();
    final allReviewed =
        items.isNotEmpty &&
        items.every((item) => item.verificationStatus != 'needs_review');
    final hasVerified = items.any(
      (item) => item.verificationStatus == 'verified',
    );
    return SafeArea(
      top: false,
      child: Material(
        elevation: 3,
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('confirm-reviewed-prescription'),
                  onPressed: allReviewed && hasVerified && !_confirming
                      ? () => _confirm(record)
                      : null,
                  icon: _confirming
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_circle_outline),
                  label: Text(
                    _confirming ? 'Confirming…' : 'Confirm reviewed medicines',
                  ),
                ),
              ),
              if (!allReviewed || !hasVerified)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                    'Verify or reject each item, then verify at least one.',
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _saveItem(int itemId, Map<String, dynamic> values) async {
    try {
      final item = await ref
          .read(prescriptionRepositoryProvider)
          .reviewItem(widget.prescriptionId, itemId, values: values);
      if (mounted) setState(() => _updatedItems[itemId] = item);
      ref.invalidate(prescriptionHistoryProvider);
      if (mounted) _showMessage('Medicine review saved.');
    } on Exception catch (error) {
      if (mounted) {
        _showMessage(prescriptionErrorMessage(error), error: true);
      }
      rethrow;
    }
  }
}

bool _hasNoMedicineDetails(PrescriptionItem item) =>
    !item.userCorrected &&
    item.medicationId == null &&
    item.medicineName == null &&
    item.brandName == null &&
    item.genericName == null &&
    (item.activeIngredients == null || item.activeIngredients!.isEmpty) &&
    item.strength == null &&
    item.dosage == null &&
    item.dosageUnit == null &&
    item.dosageForm == null &&
    item.route == null &&
    item.frequency == null &&
    item.durationDays == null &&
    item.durationText == null &&
    item.timing == null &&
    item.foodInstructions == null &&
    item.routeText == null &&
    item.instructions == null &&
    item.sourceText == null &&
    item.scheduleTime == null &&
    (item.scheduleDays == null || item.scheduleDays!.isEmpty) &&
    item.ambiguousFields.isEmpty;

typedef _SavePrescriptionItem = Future<void> Function(
  Map<String, dynamic> values,
);

class _PrescriptionItemReviewCard extends StatefulWidget {
  const _PrescriptionItemReviewCard({
    required this.item,
    required this.editable,
    required this.onSave,
    required this.onError,
    super.key,
  });

  final PrescriptionItem item;
  final bool editable;
  final _SavePrescriptionItem onSave;
  final ValueChanged<String> onError;

  @override
  State<_PrescriptionItemReviewCard> createState() =>
      _PrescriptionItemReviewCardState();
}

class _PrescriptionItemReviewCardState
    extends State<_PrescriptionItemReviewCard> {
  final _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _controllers;
  late Set<String> _uncertainFields;
  late Set<String> _scheduleDays;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _controllers = {
      'medicine_name': TextEditingController(text: item.medicineName ?? ''),
      'brand_name': TextEditingController(text: item.brandName ?? ''),
      'generic_name': TextEditingController(text: item.genericName ?? ''),
      'active_ingredients': TextEditingController(
        text:
            item.activeIngredients
                ?.map(
                  (ingredient) => ingredient.amount == null
                      ? ingredient.name
                      : '${ingredient.name} | ${ingredient.amount}',
                )
                .join('\n') ??
            '',
      ),
      'strength': TextEditingController(text: item.strength ?? ''),
      'dosage': TextEditingController(text: item.dosage ?? ''),
      'dosage_unit': TextEditingController(text: item.dosageUnit ?? ''),
      'dosage_form': TextEditingController(text: item.dosageForm ?? ''),
      'frequency': TextEditingController(text: item.frequency ?? ''),
      'duration_days': TextEditingController(
        text: item.durationDays?.toString() ?? '',
      ),
      'duration_text': TextEditingController(text: item.durationText ?? ''),
      'timing': TextEditingController(text: item.timing ?? ''),
      'food_instructions': TextEditingController(
        text: item.foodInstructions ?? '',
      ),
      'route_text': TextEditingController(text: item.routeText ?? ''),
      'route': TextEditingController(text: item.route ?? ''),
      'instructions': TextEditingController(text: item.instructions ?? ''),
      'source_text': TextEditingController(text: item.sourceText ?? ''),
      'schedule_time': TextEditingController(
        text: item.scheduleTime == null
            ? ''
            : item.scheduleTime!.substring(0, 5),
      ),
    };
    _uncertainFields = item.ambiguousFields.toSet();
    _scheduleDays = item.scheduleDays?.toSet() ?? {};
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save(String status) async {
    if (_saving) return;
    if (status == 'verified' && _uncertainFields.isNotEmpty) {
      widget.onError(
        'Resolve or clear uncertain fields before verifying this medicine.',
      );
      return;
    }
    if (status == 'verified' &&
        _controllers['medicine_name']!.text.trim().isEmpty) {
      widget.onError('Enter a medicine name before verifying this item.');
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final durationText = _controllers['duration_days']!.text.trim();
    final values = <String, dynamic>{
      'medicine_name': _optionalText('medicine_name'),
      'brand_name': _optionalText('brand_name'),
      'generic_name': _optionalText('generic_name'),
      'active_ingredients': _activeIngredients(),
      'strength': _optionalText('strength'),
      'dosage': _optionalText('dosage'),
      'dosage_unit': _optionalText('dosage_unit'),
      'dosage_form': _optionalText('dosage_form'),
      'route': _optionalText('route'),
      'frequency': _optionalText('frequency'),
      'duration_days': durationText.isEmpty ? null : int.parse(durationText),
      'duration_text': _optionalText('duration_text'),
      'timing': _optionalText('timing'),
      'food_instructions': _optionalText('food_instructions'),
      'route_text': _optionalText('route_text'),
      'instructions': _optionalText('instructions'),
      'source_text': _optionalText('source_text'),
      'ambiguous_fields': _uncertainFields.toList()..sort(),
      'verification_status': status,
      'schedule_time': _optionalText('schedule_time'),
      'schedule_days': _scheduleDays.isEmpty
          ? null
          : (_scheduleDays.toList()..sort()),
    };
    try {
      await widget.onSave(values);
    } on Exception {
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reject() async {
    final rejected = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reject this extracted item?'),
        content: const Text(
          'This item will not create a medication record. You can still '
          'confirm other verified medicines on the prescription.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('reject-prescription-item-dialog'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reject item'),
          ),
        ],
      ),
    );
    if (rejected == true && mounted) await _save('rejected');
  }

  String? _optionalText(String field) {
    final value = _controllers[field]!.text.trim();
    return value.isEmpty ? null : value;
  }

  List<Map<String, dynamic>>? _activeIngredients() {
    final lines = _controllers['active_ingredients']!.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    final ingredients = <Map<String, dynamic>>[];
    for (final line in lines) {
      final values = line.split('|');
      final name = values.first.trim();
      final amount = values.length == 2 ? values[1].trim() : '';
      ingredients.add({'name': name, 'amount': amount.isEmpty ? null : amount});
    }
    return ingredients.isEmpty ? null : ingredients;
  }

  String? _validateIngredients(String? value) {
    final lines = (value ?? '')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.length > 20) return 'Enter no more than 20 ingredients';
    for (final line in lines) {
      final parts = line.split('|');
      if (parts.length > 2 || parts.first.trim().isEmpty) {
        return 'Use one ingredient per line: name | amount';
      }
      if (parts.first.trim().length > 200 ||
          (parts.length == 2 && parts[1].trim().length > 100)) {
        return 'Ingredient name or amount is too long';
      }
    }
    return null;
  }

  Widget _editableField(
    MapEntry<String, String> entry,
    PrescriptionItem item,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      key: Key('prescription-${item.id}-${entry.key}'),
      controller: _controllers[entry.key],
      readOnly: !widget.editable || _saving,
      keyboardType: entry.key == 'duration_days'
          ? TextInputType.number
          : TextInputType.text,
      maxLines: entry.key == 'instructions' || entry.key == 'active_ingredients'
          ? 3
          : 1,
      maxLength: entry.key == 'active_ingredients' ? 3000 : null,
      decoration: InputDecoration(
        labelText: entry.value,
        hintText: _controllers[entry.key]!.text.isEmpty
            ? 'Not provided — leave blank if unknown'
            : null,
        helperText: item.ambiguousFields.contains(entry.key)
            ? 'Uncertain — check the image'
            : _controllers[entry.key]!.text.isEmpty
            ? 'Unknown — leave blank'
            : item.userCorrected
            ? 'Manual entry — verify'
            : 'AI-extracted — verify',
        border: const OutlineInputBorder(),
      ),
      validator: entry.key == 'duration_days'
          ? (value) {
              final text = value?.trim() ?? '';
              if (text.isEmpty) return null;
              final duration = int.tryParse(text);
              if (duration == null || duration < 1 || duration > 3650) {
                return 'Enter a whole number from 1 to 3650';
              }
              return null;
            }
          : entry.key == 'active_ingredients'
          ? _validateIngredients
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.medication_outlined),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item.medicineName ?? 'Medicine name not identified',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  _statusChip(item.verificationStatus),
                ],
              ),
              if (item.extractionConfidence != null) ...[
                const SizedBox(height: 8),
                Text(
                  'AI confidence: '
                  '${(item.extractionConfidence! * 100).round()}%',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if ((item.genericName?.isNotEmpty ?? false) ||
                  (item.activeIngredients?.isNotEmpty ?? false)) ...[
                const SizedBox(height: 8),
                Text(
                  [
                    if (item.genericName != null)
                      'Generic: ${item.genericName}',
                    if (item.activeIngredients != null)
                      'Ingredients: ${item.activeIngredients!.map((entry) => [entry.name, entry.amount].whereType<String>().join(' ')).join(', ')}',
                  ].join('\n'),
                ),
              ],
              if (widget.editable) ...[
                const SizedBox(height: 12),
                for (final entry in _reviewFields.entries.where(
                  (entry) =>
                      _primaryReviewFieldKeys.contains(entry.key) &&
                      entry.key != 'route',
                ))
                  _editableField(entry, item),
                ExpansionTile(
                  key: Key('prescription-${item.id}-more-details'),
                  initiallyExpanded: item.ambiguousFields.isNotEmpty,
                  title: const Text('More extracted details'),
                  subtitle: const Text(
                    'Route, frequency, duration and instructions',
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  children: [
                    for (final entry in _reviewFields.entries.where(
                      (entry) => !_primaryReviewFieldKeys.contains(entry.key),
                    ))
                      _editableField(entry, item),
                    DropdownButtonFormField<String>(
                      key: Key('prescription-${item.id}-route'),
                      initialValue: _controllers['route']!.text,
                      decoration:
                          const InputDecoration(
                            labelText: 'Route',
                            border: OutlineInputBorder(),
                          ).copyWith(
                            helperText: item.ambiguousFields.contains('route')
                                ? 'Uncertain — check the image'
                                : _controllers['route']!.text.isEmpty
                                ? 'Unknown — do not guess'
                                : 'AI-extracted — verify',
                          ),
                      items: const [
                        DropdownMenuItem(
                          value: '',
                          child: Text('Not provided'),
                        ),
                        DropdownMenuItem(value: 'oral', child: Text('Oral')),
                        DropdownMenuItem(
                          value: 'topical',
                          child: Text('Topical'),
                        ),
                        DropdownMenuItem(
                          value: 'inhalation',
                          child: Text('Inhalation'),
                        ),
                        DropdownMenuItem(
                          value: 'injection',
                          child: Text('Injection'),
                        ),
                        DropdownMenuItem(value: 'other', child: Text('Other')),
                      ],
                      onChanged: !widget.editable || _saving
                          ? null
                          : (value) =>
                                _controllers['route']!.text = value ?? '',
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      key: Key('prescription-${item.id}-schedule-time'),
                      controller: _controllers['schedule_time'],
                      enabled: !_saving,
                      keyboardType: TextInputType.datetime,
                      decoration: const InputDecoration(
                        labelText: 'Reminder time (optional)',
                        helperText:
                            'Only set if specified on the prescription.',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        final text = value?.trim() ?? '';
                        if (text.isEmpty) return null;
                        if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$')
                            .hasMatch(text)) {
                          return 'Use 24-hour HH:MM format';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Schedule weekdays (optional)',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Wrap(
                      spacing: 4,
                      children: [
                        for (final day in const [
                          'monday',
                          'tuesday',
                          'wednesday',
                          'thursday',
                          'friday',
                          'saturday',
                          'sunday',
                        ])
                          FilterChip(
                            label: Text(day.substring(0, 3).toUpperCase()),
                            selected: _scheduleDays.contains(day),
                            onSelected: !widget.editable || _saving
                                ? null
                                : (selected) => setState(() {
                                    if (selected) {
                                      _scheduleDays.add(day);
                                    } else {
                                      _scheduleDays.remove(day);
                                    }
                                  }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Mark uncertain fields',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final entry in _uncertaintyLabels.entries)
                          FilterChip(
                            key: Key('uncertain-${item.id}-${entry.key}'),
                            label: Text(entry.value),
                            selected: _uncertainFields.contains(entry.key),
                            onSelected: _saving
                                ? null
                                : (selected) => setState(() {
                                    if (selected) {
                                      _uncertainFields.add(entry.key);
                                    } else {
                                      _uncertainFields.remove(entry.key);
                                    }
                                  }),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_saving) const LinearProgressIndicator(),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _saving ? null : () => _save('needs_review'),
                      child: const Text('Save for later'),
                    ),
                    FilledButton(
                      key: Key('verify-prescription-item-${item.id}'),
                      onPressed: _saving ? null : () => _save('verified'),
                      child: const Text('Verify medicine'),
                    ),
                    TextButton(
                      key: Key('reject-prescription-item-${item.id}'),
                      onPressed: _saving ? null : _reject,
                      child: Text(
                        'Reject item',
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                const SizedBox(height: 10),
                for (final entry in _reviewFields.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 132,
                          child: Text(
                            entry.value,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            _controllers[entry.key]!.text.isEmpty
                                ? 'Not provided'
                                : _controllers[entry.key]!.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (item.medicationId != null)
                  TextButton.icon(
                    onPressed: () =>
                        context.go('/medicines/${item.medicationId}'),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open medication'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Widget _statusChip(String status) => Chip(
  label: Text(_label(status)),
  avatar: Icon(switch (status) {
    'verified' => Icons.verified_outlined,
    'rejected' => Icons.cancel_outlined,
    _ => Icons.pending_outlined,
  }, size: 18),
);

class _MissingImage extends StatelessWidget {
  const _MissingImage();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(24),
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: const Column(
      children: [
        Icon(Icons.broken_image_outlined),
        SizedBox(height: 8),
        Text('Prescription image is unavailable on this device.'),
      ],
    ),
  );
}

class _PrescriptionMetadataEditor extends StatefulWidget {
  const _PrescriptionMetadataEditor({
    required this.record,
    required this.editable,
    required this.onSave,
    super.key,
  });

  final PrescriptionRecord record;
  final bool editable;
  final Future<void> Function({
    required String? doctorName,
    required String? healthcareFacility,
    required DateTime? prescriptionDate,
    required String? notes,
  })
  onSave;

  @override
  State<_PrescriptionMetadataEditor> createState() =>
      _PrescriptionMetadataEditorState();
}

class _PrescriptionMetadataEditorState
    extends State<_PrescriptionMetadataEditor> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _doctorController;
  late final TextEditingController _facilityController;
  late final TextEditingController _dateController;
  late final TextEditingController _notesController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final record = widget.record;
    _doctorController = TextEditingController(text: record.doctorName ?? '');
    _facilityController = TextEditingController(
      text: record.healthcareFacility ?? '',
    );
    _dateController = TextEditingController(
      text: record.prescriptionDate == null
          ? ''
          : _formatDate(record.prescriptionDate!),
    );
    _notesController = TextEditingController(text: record.notes ?? '');
  }

  @override
  void dispose() {
    _doctorController.dispose();
    _facilityController.dispose();
    _dateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final dateText = _dateController.text.trim();
    setState(() => _saving = true);
    await widget.onSave(
      doctorName: _doctorController.text,
      healthcareFacility: _facilityController.text,
      prescriptionDate: dateText.isEmpty ? null : DateTime.parse(dateText),
      notes: _notesController.text,
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      title: const Text('Prescription details'),
      initiallyExpanded: false,
      childrenPadding: const EdgeInsets.all(16),
      children: [
        Form(
          key: _formKey,
          child: Column(
            children: [
              TextFormField(
                controller: _doctorController,
                enabled: widget.editable && !_saving,
                maxLength: 200,
                decoration: const InputDecoration(labelText: 'Doctor name'),
              ),
              TextFormField(
                controller: _facilityController,
                enabled: widget.editable && !_saving,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Healthcare facility',
                ),
              ),
              TextFormField(
                controller: _dateController,
                enabled: widget.editable && !_saving,
                decoration: const InputDecoration(
                  labelText: 'Prescription date (YYYY-MM-DD)',
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return null;
                  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$')
                      .firstMatch(text);
                  if (match == null) return 'Enter a date as YYYY-MM-DD';
                  final date = DateTime(
                    int.parse(match[1]!),
                    int.parse(match[2]!),
                    int.parse(match[3]!),
                  );
                  if (_formatDate(date) != text) return 'Enter a valid date';
                  return null;
                },
              ),
              TextFormField(
                controller: _notesController,
                enabled: widget.editable && !_saving,
                maxLength: 5000,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Notes'),
              ),
              if (widget.editable)
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save details'),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

String _formatDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _label(String value) => value
    .split('_')
    .map(
      (word) =>
          word.isEmpty ? word : '${word[0].toUpperCase()}${word.substring(1)}',
    )
    .join(' ');

String _ocrStatusLabel(String status) => switch (status) {
  'completed' => 'AI-extracted · unverified',
  'pending' => 'OCR processing',
  'failed' => 'OCR failed',
  _ => 'OCR not run',
};
