import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/widgets/feedback_widgets.dart';
import '../../reminders/providers.dart';
import '../data/management_refresh.dart';
import '../data/medication.dart';
import '../data/medication_management_models.dart';
import '../data/medication_repository_exception.dart';
import '../providers.dart';

class MedicationFormScreen extends ConsumerWidget {
  const MedicationFormScreen({
    this.medicationId,
    this.initialMedication,
    super.key,
  });

  final int? medicationId;
  final Medication? initialMedication;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (medicationId == null) {
      return const _MedicationForm();
    }
    if (initialMedication != null) {
      return _MedicationForm(initialMedication: initialMedication);
    }
    final medication = ref.watch(medicationProvider(medicationId!));
    return medication.when(
      loading: () => Scaffold(
        appBar: AppBar(title: const Text('Edit medicine')),
        body: const LoadingView(label: 'Loading medicine details'),
      ),
      error: (error, _) => Scaffold(
        appBar: AppBar(title: const Text('Edit medicine')),
        body: ErrorView(
          message: error is MedicationRepositoryException
              ? error.message
              : error is AppException
              ? error.message
              : 'Could not load medicine details.',
          onRetry: () => ref.invalidate(medicationProvider(medicationId!)),
        ),
      ),
      data: (value) => _MedicationForm(initialMedication: value),
    );
  }
}

class _MedicationForm extends ConsumerStatefulWidget {
  const _MedicationForm({this.initialMedication});

  final Medication? initialMedication;

  @override
  ConsumerState<_MedicationForm> createState() => _MedicationFormState();
}

class _MedicationFormState extends ConsumerState<_MedicationForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _genericController;
  late final TextEditingController _strengthController;
  late final TextEditingController _dosageController;
  late final TextEditingController _dosageUnitController;
  late final TextEditingController _dosageFormController;
  late final TextEditingController _frequencyController;
  late final TextEditingController _instructionsController;
  String? _route;
  DateTime? _startDate;
  DateTime? _endDate;
  MedicationIdentityResult? _identityResult;
  String? _identityError;
  bool _checkingIdentity = false;
  bool _includeVerifiedIngredients = false;
  bool _showOptionalDetails = false;
  bool _saving = false;

  bool get _isEditing => widget.initialMedication != null;

  @override
  void initState() {
    super.initState();
    final medication = widget.initialMedication;
    _showOptionalDetails = medication != null;
    _nameController = TextEditingController(text: medication?.name ?? '');
    _genericController = TextEditingController(
      text: medication?.genericName ?? '',
    );
    _strengthController = TextEditingController(
      text: medication?.strength ?? '',
    );
    _dosageController = TextEditingController(text: medication?.dosage ?? '');
    _dosageUnitController = TextEditingController(
      text: medication?.dosageUnit ?? '',
    );
    _dosageFormController = TextEditingController(
      text: medication?.dosageForm ?? '',
    );
    _frequencyController = TextEditingController(
      text: medication?.frequency ?? '',
    );
    _instructionsController = TextEditingController(
      text: medication?.instructions ?? '',
    );
    _route = medication?.route;
    _startDate = medication?.startDate;
    _endDate = medication?.endDate;
    _nameController.addListener(_identityInputsChanged);
    _strengthController.addListener(_identityInputsChanged);
    _dosageFormController.addListener(_identityInputsChanged);
  }

  @override
  void dispose() {
    _nameController
      ..removeListener(_identityInputsChanged)
      ..dispose();
    _genericController.dispose();
    _strengthController
      ..removeListener(_identityInputsChanged)
      ..dispose();
    _dosageFormController
      ..removeListener(_identityInputsChanged)
      ..dispose();
    _dosageController.dispose();
    _dosageUnitController.dispose();
    _frequencyController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  void _identityInputsChanged() {
    if (_identityResult == null &&
        _identityError == null &&
        !_includeVerifiedIngredients) {
      return;
    }
    setState(() {
      _identityResult = null;
      _identityError = null;
      _includeVerifiedIngredients = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = _isEditing ? 'Edit medicine' : 'Add medicine';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Form(
            key: _formKey,
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                    children: [
                      Text(
                        _isEditing ? 'Update the saved details.' : 'Enter what you know. Leave unknown details blank.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        key: const Key('medicine-name'),
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        maxLength: 200,
                        decoration: const InputDecoration(
                          labelText: 'Medicine name *',
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            (value == null || value.trim().isEmpty)
                            ? 'Enter a medicine name'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      ListTile(
                        key: const Key('medicine-more-details'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('More details'),
                        subtitle: const Text(
                          'Dose, schedule, instructions, identity',
                        ),
                        trailing: Icon(
                          _showOptionalDetails
                              ? Icons.expand_less
                              : Icons.expand_more,
                        ),
                        onTap: () => setState(
                          () => _showOptionalDetails = !_showOptionalDetails,
                        ),
                      ),
                      if (_showOptionalDetails) ...[
                        TextFormField(
                          controller: _dosageFormController,
                          maxLength: 100,
                          decoration: const InputDecoration(
                            labelText: 'Dosage form (optional)',
                            hintText: 'tablet, capsule, liquid, etc.',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _genericController,
                          textCapitalization: TextCapitalization.words,
                          maxLength: 200,
                          decoration: const InputDecoration(
                            labelText: 'Generic name (optional)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _strengthController,
                          maxLength: 100,
                          decoration: const InputDecoration(
                            labelText: 'Strength (optional)',
                            hintText: 'As shown on the package',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TextFormField(
                                key: const Key('medicine-dosage'),
                                controller: _dosageController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Dose amount (optional)',
                                  border: OutlineInputBorder(),
                                ),
                                validator: _validateDosage,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _dosageUnitController,
                                maxLength: 50,
                                decoration: const InputDecoration(
                                  labelText: 'Dose unit (optional)',
                                  hintText: 'tablet, ml, etc.',
                                  border: OutlineInputBorder(),
                                  counterText: '',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _frequencyController,
                          maxLength: 200,
                          decoration: const InputDecoration(
                            labelText: 'Frequency (optional)',
                            hintText: 'Use only the prescribed instructions',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String?>(
                          initialValue: _route,
                          decoration: const InputDecoration(
                            labelText: 'Route (optional)',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text('Not specified'),
                            ),
                            DropdownMenuItem(
                              value: 'oral',
                              child: Text('Oral'),
                            ),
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
                            DropdownMenuItem(
                              value: 'other',
                              child: Text('Other'),
                            ),
                          ],
                          onChanged: (value) {
                            setState(() {
                              _route = value;
                              _identityResult = null;
                              _identityError = null;
                              _includeVerifiedIngredients = false;
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        _DateField(
                          label: 'Start date (optional)',
                          date: _startDate,
                          onSelected: (date) =>
                              setState(() => _startDate = date),
                        ),
                        const SizedBox(height: 10),
                        _DateField(
                          label: 'End date (optional)',
                          date: _endDate,
                          onSelected: (date) => setState(() => _endDate = date),
                        ),
                        if (_startDate != null &&
                            _endDate != null &&
                            _endDate!.isBefore(_startDate!))
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'End date cannot be earlier than start date',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _instructionsController,
                          minLines: 2,
                          maxLines: 5,
                          maxLength: 5000,
                          decoration: const InputDecoration(
                            labelText: 'Instructions (optional)',
                            alignLabelWithHint: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 20),
                        SectionHeading('Medication identity'),
                        const SizedBox(height: 6),
                        Text(
                          'Optional RxNorm lookup sends entered details to the U.S. National Library of Medicine. It is not a safety check.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _checkingIdentity ? null : _lookupIdentity,
                          icon: _checkingIdentity
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.manage_search_outlined),
                          label: Text(
                            _checkingIdentity
                                ? 'Checking identity'
                                : 'Check RxNorm identity',
                          ),
                        ),
                        if (_identityError != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            _identityError!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ],
                        if (_identityResult case final result?) ...[
                          const SizedBox(height: 10),
                          _IdentityLookupResult(result: result),
                          if (result.status == 'resolved' &&
                              result
                                      .identity
                                      ?.verifiedIngredientRecords
                                      .isNotEmpty ==
                                  true)
                            CheckboxListTile(
                              key: const Key('include-verified-ingredients'),
                              value: _includeVerifiedIngredients,
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Include RxNorm-confirmed ingredients',
                              ),
                              subtitle: const Text(
                                'Only provider-resolved ingredient names are added; no strength or dose is inferred.',
                              ),
                              onChanged: (value) => setState(
                                () => _includeVerifiedIngredients =
                                    value ?? false,
                              ),
                            ),
                        ],
                        if (_isEditing &&
                            (widget
                                    .initialMedication
                                    ?.activeIngredients
                                    ?.isNotEmpty ??
                                false)) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Previously recorded ingredients',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.initialMedication!.activeIngredients!
                                .map((item) => item['name']?.toString())
                                .whereType<String>()
                                .where((name) => name.isNotEmpty)
                                .join(', '),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: const Key('save-medication'),
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(_saving ? 'Saving' : 'Save medicine'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String? _validateDosage(String? value) {
    final input = value?.trim() ?? '';
    if (input.isEmpty) return null;
    final amount = num.tryParse(input);
    if (amount == null || amount <= 0) {
      return 'Enter a number greater than zero';
    }
    if (!RegExp(r'^\d{1,7}(\.\d{1,3})?$').hasMatch(input)) {
      return 'Use up to 3 decimal places';
    }
    return null;
  }

  Future<void> _lookupIdentity() async {
    if (_nameController.text.trim().isEmpty) {
      setState(() => _identityError = 'Enter a medicine name first.');
      return;
    }
    setState(() {
      _checkingIdentity = true;
      _identityError = null;
      _identityResult = null;
    });
    try {
      final result = await ref
          .read(medicationRelatedRepositoryProvider)
          .lookupIdentity(
            name: _nameController.text,
            strength: _strengthController.text,
            dosageForm: _dosageFormController.text,
            route: _route,
          );
      if (mounted) setState(() => _identityResult = result);
    } on AppException catch (error) {
      if (mounted) setState(() => _identityError = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _identityError = 'Could not check the medicine identity.',
        );
      }
    } finally {
      if (mounted) setState(() => _checkingIdentity = false);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_startDate != null &&
        _endDate != null &&
        _endDate!.isBefore(_startDate!)) {
      return;
    }

    setState(() => _saving = true);
    final medication = widget.initialMedication;
    final identity = _identityResult?.identity;
    final existingIngredients = medication?.activeIngredients;
    final values = <String, dynamic>{
      'medicine_name': _nameController.text.trim(),
      'generic_name': _optional(_genericController.text),
      'active_ingredients': _includeVerifiedIngredients
          ? identity?.verifiedIngredientRecords
          : existingIngredients,
      'strength': _optional(_strengthController.text),
      'dosage': _optional(_dosageController.text),
      'dosage_unit': _optional(_dosageUnitController.text),
      'dosage_form': _optional(_dosageFormController.text),
      'route': _route,
      'frequency': _optional(_frequencyController.text),
      'instructions': _instructionsController.text.trim(),
      'start_date': _startDate == null ? null : _formatDate(_startDate!),
      'end_date': _endDate == null ? null : _formatDate(_endDate!),
      if (medication == null) 'status': 'active',
    };

    try {
      final repository = ref.read(medicationRepositoryProvider);
      late final Medication savedMedication;
      if (medication == null) {
        savedMedication = await repository.create(values);
      } else {
        savedMedication = await repository.update(medication.id, values);
      }
      if (_includeVerifiedIngredients &&
          _identityResult?.status == 'resolved') {
        await ref
            .read(medicationRelatedRepositoryProvider)
            .saveResolution(savedMedication, _identityResult!);
      }
      if (!mounted) return;
      refreshLocalMedicationViews(
        ref,
        medicationId: medication?.id,
        refreshSafety: true,
      );
      await ref
          .read(reminderNotificationControllerProvider.notifier)
          .onLocalDataChanged();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            medication == null ? 'Medicine added' : 'Medicine details updated',
          ),
        ),
      );
      context.pop();
    } on MedicationRepositoryException catch (error) {
      if (mounted) _showError(error.message);
    } on AppException catch (error) {
      if (mounted) _showError(error.message);
    } catch (_) {
      if (mounted) _showError('Could not save medicine. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String? _optional(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.date,
    required this.onSelected,
  });

  final String label;
  final DateTime? date;
  final ValueChanged<DateTime?> onSelected;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(date == null ? 'Not recorded' : _formatDate(date!)),
        ),
        IconButton(
          tooltip: 'Choose $label',
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: date ?? DateTime.now(),
              firstDate: DateTime(1900),
              lastDate: DateTime(2100),
            );
            if (picked != null) onSelected(picked);
          },
          icon: const Icon(Icons.calendar_today_outlined),
        ),
        if (date != null)
          IconButton(
            tooltip: 'Clear $label',
            onPressed: () => onSelected(null),
            icon: const Icon(Icons.close),
          ),
      ],
    ),
  );
}

class _IdentityLookupResult extends StatelessWidget {
  const _IdentityLookupResult({required this.result});

  final MedicationIdentityResult result;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StatusPill(
              label: _identityStatusLabel(result.status),
              color: result.status == 'resolved'
                  ? colorScheme.primary
                  : colorScheme.tertiary,
            ),
            const SizedBox(height: 8),
            Text(result.message),
            if (result.identity case final identity?) ...[
              const SizedBox(height: 10),
              Text(
                identity.canonicalName,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text('RxNorm ${identity.providerIdentifier}'),
              if (identity.ingredients.isNotEmpty)
                Text(
                  'Verified ingredients: ${identity.ingredients.map((item) => item.canonicalName).join(', ')}',
                ),
              SelectableText(identity.sourceUrl),
            ],
            for (final candidate in result.candidates) ...[
              const Divider(),
              Text(candidate.canonicalName),
              Text(
                [
                  'RxNorm ${candidate.providerIdentifier}',
                  if (candidate.strength != null) candidate.strength!,
                  if (candidate.dosageForm != null) candidate.dosageForm!,
                ].join(' · '),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _identityStatusLabel(String status) => switch (status) {
  'resolved' => 'Resolved',
  'ambiguous' => 'Ambiguous',
  'unavailable' => 'Unavailable',
  _ => 'Unresolved',
};

String _formatDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
