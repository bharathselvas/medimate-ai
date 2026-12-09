import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../../home/providers.dart';
import '../../../features/safety/providers.dart';
import '../../reminders/data/profile_time.dart';
import '../../reminders/providers.dart';
import '../data/profile_models.dart';
import '../data/profile_repository_exception.dart';
import '../providers.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _deleting = false;

  @override
  Widget build(BuildContext context) {
    final overview = ref.watch(profileOverviewProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Health profile'),
        actions: [
          IconButton(
            tooltip: 'Refresh profile',
            onPressed: () => _refresh(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: overview.when(
        loading: () => const LoadingView(label: 'Loading your profile'),
        error: (error, _) => ErrorView(
          message: 'Could not load the health profile.',
          onRetry: () => ref.invalidate(profileOverviewProvider),
        ),
        data: (data) => _dashboard(data),
      ),
    );
  }

  Widget _dashboard(ProfileOverview data) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 860),
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
          children: [
            Text(
              'Keep your health details up to date. Information is stored '
              'on this device.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 18),
            SectionHeading(
              'Personal information',
              trailing: TextButton.icon(
                key: const Key('edit-profile'),
                onPressed: () => _editProfile(data.profile),
                icon: const Icon(Icons.edit_outlined),
                label: Text(data.profile == null ? 'Create' : 'Edit'),
              ),
            ),
            const SizedBox(height: 8),
            _PersonalInformationCard(profile: data.profile),
            const SizedBox(height: 22),
            SectionHeading(
              'Known allergies',
              trailing: IconButton(
                key: const Key('add-allergy'),
                tooltip: 'Add allergy',
                onPressed: () => _editAllergy(null),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ),
            const SizedBox(height: 6),
            const _NoticeCard(
              icon: Icons.info_outline,
              text:
                  'Allergy descriptions are user-entered and are not '
                  'clinically verified. Ingredient identity matching and '
                  'safety screening may be incomplete.',
            ),
            const SizedBox(height: 6),
            if (data.allergies.isEmpty)
              const _EmptySection(
                text: 'No allergy records are stored on this device.',
              )
            else
              for (final allergy in data.allergies)
                _RecordCard(
                  key: Key('allergy-${allergy.id}'),
                  recordKey: 'allergy-${allergy.id}',
                  icon: Icons.warning_amber_outlined,
                  title: allergy.name,
                  details: [
                    if (allergy.reaction?.isNotEmpty == true)
                      'Reaction: ${allergy.reaction}',
                    if (allergy.severity?.isNotEmpty == true)
                      'Severity: ${allergy.severity}',
                    if (allergy.notes?.isNotEmpty == true)
                      'Notes: ${allergy.notes}',
                  ],
                  onEdit: () => _editAllergy(allergy),
                  onDelete: () => _deleteAllergy(allergy),
                  deleting: _deleting,
                ),
            const SizedBox(height: 22),
            SectionHeading(
              'Medical conditions',
              trailing: IconButton(
                key: const Key('add-condition'),
                tooltip: 'Add condition',
                onPressed: () => _editCondition(null),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ),
            const SizedBox(height: 6),
            const _NoticeCard(
              icon: Icons.health_and_safety_outlined,
              text:
                  'These are records you provide. MediMate does not diagnose '
                  'or infer conditions from your medicines or conversations.',
            ),
            const SizedBox(height: 6),
            if (data.conditions.isEmpty)
              const _EmptySection(
                text: 'No condition records are stored on this device.',
              )
            else
              for (final condition in data.conditions)
                _RecordCard(
                  key: Key('condition-${condition.id}'),
                  recordKey: 'condition-${condition.id}',
                  icon: Icons.health_and_safety_outlined,
                  title: condition.name,
                  details: [
                    if (condition.diagnosedDate case final date?)
                      'Diagnosed: $date',
                    if (condition.notes?.isNotEmpty == true)
                      'Notes: ${condition.notes}',
                  ],
                  onEdit: () => _editCondition(condition),
                  onDelete: () => _deleteCondition(condition),
                  deleting: _deleting,
                ),
          ],
        ),
      ),
    ),
  );

  Future<void> _refresh() async {
    ref.invalidate(profileOverviewProvider);
    try {
      await ref.read(profileOverviewProvider.future);
    } on ProfileRepositoryException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not refresh the health profile.');
    }
  }

  Future<void> _editProfile(HealthProfile? profile) async {
    String? savedTimezone;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _ProfileEditorDialog(
        profile: profile,
        onSave: (fullName, dateOfBirth, sex, timezone) async {
          await ref
              .read(profileRepositoryProvider)
              .saveProfile(
                fullName: fullName,
                dateOfBirth: dateOfBirth,
                sex: sex,
                timezone: timezone,
              );
          savedTimezone = timezone;
        },
      ),
    );
    if (saved != true || !mounted) return;
    ref
      ..invalidate(profileOverviewProvider)
      ..invalidate(profileProvider)
      ..invalidate(profileTimezoneProvider)
      ..invalidate(todayDosesProvider)
      ..invalidate(homeOverviewProvider);
    if (profile?.timezone != savedTimezone) {
      await ref
          .read(reminderNotificationControllerProvider.notifier)
          .onLocalDataChanged();
    }
    _showMessage('Personal information saved.');
  }

  Future<void> _editAllergy(AllergyRecord? allergy) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _AllergyEditorDialog(
        allergy: allergy,
        onSave: (name, reaction, severity, notes) async {
          await ref
              .read(profileRepositoryProvider)
              .saveAllergy(
                id: allergy?.id,
                name: name,
                reaction: reaction,
                severity: severity,
                notes: notes,
              );
        },
      ),
    );
    if (saved != true || !mounted) return;
    _invalidateAllergyData();
    _showMessage(allergy == null ? 'Allergy added.' : 'Allergy updated.');
  }

  Future<void> _editCondition(ConditionRecord? condition) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _ConditionEditorDialog(
        condition: condition,
        onSave: (name, notes, diagnosedDate) async {
          await ref
              .read(profileRepositoryProvider)
              .saveCondition(
                id: condition?.id,
                name: name,
                notes: notes,
                diagnosedDate: diagnosedDate,
              );
        },
      ),
    );
    if (saved != true || !mounted) return;
    ref.invalidate(profileOverviewProvider);
    _showMessage(condition == null ? 'Condition added.' : 'Condition updated.');
  }

  Future<void> _deleteAllergy(AllergyRecord allergy) async {
    if (!await _confirmDelete('allergy', allergy.name) || !mounted) return;
    await _deleteRecord(
      () => ref.read(profileRepositoryProvider).deleteAllergy(allergy.id),
      'Allergy deleted.',
      refreshSafety: true,
    );
  }

  Future<void> _deleteCondition(ConditionRecord condition) async {
    if (!await _confirmDelete('condition', condition.name) || !mounted) return;
    await _deleteRecord(
      () => ref.read(profileRepositoryProvider).deleteCondition(condition.id),
      'Condition deleted.',
    );
  }

  Future<bool> _confirmDelete(String type, String name) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete $type?'),
          content: Text(
            'Delete "$name" from your health profile? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm-delete'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _deleteRecord(
    Future<void> Function() delete,
    String successMessage, {
    bool refreshSafety = false,
  }) async {
    if (_deleting) return;
    setState(() => _deleting = true);
    try {
      await delete();
      if (!mounted) return;
      ref.invalidate(profileOverviewProvider);
      if (refreshSafety) ref.invalidate(safetyAssessmentProvider);
      _showMessage(successMessage);
    } on ProfileRepositoryException catch (error) {
      if (mounted) _showMessage(_mutationError(error));
    } catch (_) {
      if (mounted) _showMessage('Could not delete this record. Try again.');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _invalidateAllergyData() {
    ref
      ..invalidate(profileOverviewProvider)
      ..invalidate(safetyAssessmentProvider);
  }

  String _mutationError(ProfileRepositoryException error) =>
      switch (error.error) {
        ProfileRepositoryError.invalidInput =>
          'Please check the entered values and try again.',
        _ => error.message,
      };

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _PersonalInformationCard extends StatelessWidget {
  const _PersonalInformationCard({required this.profile});

  final HealthProfile? profile;

  @override
  Widget build(BuildContext context) {
    if (profile == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('No personal profile yet'),
              const SizedBox(height: 4),
              const Text('Create one to add your date of birth and time zone.'),
            ],
          ),
        ),
      );
    }
    final values = <String>[
      if (profile!.fullName?.isNotEmpty == true) profile!.fullName!,
      if (profile!.dateOfBirth case final date?) 'Date of birth: $date',
      if (profile!.age case final age?) 'Age: $age years',
      if (profile!.sex?.isNotEmpty == true) 'Sex: ${profile!.sex}',
      'Time zone: ${profile!.timezone}',
    ];
    return Card(
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.person_outline)),
        title: Text(profile!.fullName ?? 'Personal profile'),
        subtitle: Text(values.skip(1).join('\n')),
        isThreeLine: values.length > 2,
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({
    required super.key,
    required this.recordKey,
    required this.icon,
    required this.title,
    required this.details,
    required this.onEdit,
    required this.onDelete,
    required this.deleting,
  });

  final String recordKey;
  final IconData icon;
  final String title;
  final List<String> details;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final bool deleting;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: details.isEmpty ? null : Text(details.join('\n')),
      isThreeLine: details.length > 1,
      trailing: Wrap(
        spacing: 0,
        children: [
          IconButton(
            key: Key('$recordKey-edit'),
            tooltip: 'Edit $title',
            onPressed: deleting ? null : onEdit,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            key: Key('$recordKey-delete'),
            tooltip: 'Delete $title',
            onPressed: deleting ? null : onDelete,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    ),
  );
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );
}

class _EmptySection extends StatelessWidget {
  const _EmptySection({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(16), child: Text(text)),
  );
}

class _ProfileEditorDialog extends StatefulWidget {
  const _ProfileEditorDialog({required this.profile, required this.onSave});

  final HealthProfile? profile;
  final Future<void> Function(
    String? fullName,
    String? dateOfBirth,
    String? sex,
    String timezone,
  )
  onSave;

  @override
  State<_ProfileEditorDialog> createState() => _ProfileEditorDialogState();
}

class _ProfileEditorDialogState extends State<_ProfileEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _sexController;
  late final TextEditingController _timezoneController;
  DateTime? _dateOfBirth;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.profile?.fullName);
    _sexController = TextEditingController(text: widget.profile?.sex);
    _timezoneController = TextEditingController(
      text: widget.profile?.timezone ?? 'UTC',
    );
    _dateOfBirth = _parseDate(widget.profile?.dateOfBirth);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _sexController.dispose();
    _timezoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.profile == null ? 'Create profile' : 'Edit profile'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DateField(
              label: 'Date of birth',
              date: _dateOfBirth,
              onSelect: _selectDateOfBirth,
              onClear: () => setState(() => _dateOfBirth = null),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('profile-name'),
              controller: _nameController,
              maxLength: 200,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Full name (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            TextFormField(
              key: const Key('profile-sex'),
              controller: _sexController,
              maxLength: 50,
              decoration: const InputDecoration(
                labelText: 'Sex (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            TextFormField(
              key: const Key('profile-timezone'),
              controller: _timezoneController,
              maxLength: 64,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Time zone (IANA)',
                hintText: 'e.g. Asia/Kolkata',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                final timezone = value?.trim() ?? '';
                if (timezone.isEmpty) return 'Enter a time zone';
                try {
                  timezoneLocation(timezone);
                } on Exception {
                  return 'Enter a valid IANA time zone';
                }
                return null;
              },
            ),
            if (_error != null) _FormError(message: _error!),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save-profile'),
        onPressed: _saving ? null : _submit,
        child: _saving
            ? const SizedBox(
                height: 18,
                width: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Save'),
      ),
    ],
  );

  Future<void> _selectDateOfBirth() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _dateOfBirth ?? DateTime(now.year - 30, now.month, now.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (date != null && mounted) setState(() => _dateOfBirth = date);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        _optionalText(_nameController.text),
        _dateOfBirth == null ? null : _dateOnly(_dateOfBirth!),
        _optionalText(_sexController.text),
        _timezoneController.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _editorError(error, 'profile');
          _saving = false;
        });
      }
    }
  }
}

class _AllergyEditorDialog extends StatefulWidget {
  const _AllergyEditorDialog({required this.allergy, required this.onSave});

  final AllergyRecord? allergy;
  final Future<void> Function(
    String name,
    String? reaction,
    String? severity,
    String? notes,
  )
  onSave;

  @override
  State<_AllergyEditorDialog> createState() => _AllergyEditorDialogState();
}

class _AllergyEditorDialogState extends State<_AllergyEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _reactionController;
  late final TextEditingController _notesController;
  String? _severity;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.allergy?.name);
    _reactionController = TextEditingController(text: widget.allergy?.reaction);
    _notesController = TextEditingController(text: widget.allergy?.notes);
    _severity = widget.allergy?.severity;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _reactionController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.allergy == null ? 'Add allergy' : 'Edit allergy'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const Key('allergy-name'),
              controller: _nameController,
              maxLength: 200,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Allergy description *',
                border: OutlineInputBorder(),
              ),
              validator: _requiredName,
            ),
            TextFormField(
              controller: _reactionController,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Reaction (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _severity ?? '',
              decoration: const InputDecoration(
                labelText: 'Severity (optional)',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: '', child: Text('Not specified')),
                DropdownMenuItem(value: 'mild', child: Text('Mild')),
                DropdownMenuItem(value: 'moderate', child: Text('Moderate')),
                DropdownMenuItem(value: 'severe', child: Text('Severe')),
                DropdownMenuItem(value: 'unknown', child: Text('Unknown')),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _severity = value),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _notesController,
              maxLength: 5000,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) _FormError(message: _error!),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save-allergy'),
        onPressed: _saving ? null : _submit,
        child: _saving
            ? const SizedBox(
                height: 18,
                width: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Save'),
      ),
    ],
  );

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        _nameController.text.trim(),
        _optionalText(_reactionController.text),
        _severity == null || _severity!.isEmpty ? null : _severity,
        _optionalText(_notesController.text),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _editorError(error, 'allergy');
          _saving = false;
        });
      }
    }
  }
}

class _ConditionEditorDialog extends StatefulWidget {
  const _ConditionEditorDialog({required this.condition, required this.onSave});

  final ConditionRecord? condition;
  final Future<void> Function(String name, String? notes, String? diagnosedDate)
  onSave;

  @override
  State<_ConditionEditorDialog> createState() => _ConditionEditorDialogState();
}

class _ConditionEditorDialogState extends State<_ConditionEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _notesController;
  DateTime? _diagnosedDate;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.condition?.name);
    _notesController = TextEditingController(text: widget.condition?.notes);
    _diagnosedDate = _parseDate(widget.condition?.diagnosedDate);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.condition == null ? 'Add condition' : 'Edit condition'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const Key('condition-name'),
              controller: _nameController,
              maxLength: 200,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Condition name *',
                border: OutlineInputBorder(),
              ),
              validator: _requiredName,
            ),
            const SizedBox(height: 12),
            _DateField(
              label: 'Diagnosed date (optional)',
              date: _diagnosedDate,
              onSelect: _selectDiagnosedDate,
              onClear: () => setState(() => _diagnosedDate = null),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _notesController,
              maxLength: 5000,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) _FormError(message: _error!),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save-condition'),
        onPressed: _saving ? null : _submit,
        child: _saving
            ? const SizedBox(
                height: 18,
                width: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Save'),
      ),
    ],
  );

  Future<void> _selectDiagnosedDate() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _diagnosedDate ?? now,
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (date != null && mounted) setState(() => _diagnosedDate = date);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        _nameController.text.trim(),
        _optionalText(_notesController.text),
        _diagnosedDate == null ? null : _dateOnly(_diagnosedDate!),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _editorError(error, 'condition');
          _saving = false;
        });
      }
    }
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.date,
    required this.onSelect,
    required this.onClear,
  });

  final String label;
  final DateTime? date;
  final VoidCallback onSelect;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    ),
    child: Row(
      children: [
        Expanded(
          child: TextButton.icon(
            onPressed: onSelect,
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(date == null ? 'Choose date' : _dateOnly(date!)),
          ),
        ),
        if (date != null)
          IconButton(
            tooltip: 'Clear date',
            onPressed: onClear,
            icon: const Icon(Icons.clear),
          ),
      ],
    ),
  );
}

class _FormError extends StatelessWidget {
  const _FormError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

String? _requiredName(String? value) {
  final name = value?.trim() ?? '';
  if (name.isEmpty) return 'Enter a name';
  if (name.length > 200) return 'Use 200 characters or fewer';
  return null;
}

String? _optionalText(String value) {
  final text = value.trim();
  return text.isEmpty ? null : text;
}

String _dateOnly(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

DateTime? _parseDate(String? value) {
  if (value == null) return null;
  return DateTime.tryParse(value);
}

String _editorError(Object error, String recordType) {
  if (error is ProfileRepositoryException) {
    if (error.error == ProfileRepositoryError.duplicateAllergy ||
        error.error == ProfileRepositoryError.duplicateCondition) {
      if (recordType == 'allergy') {
        return 'An allergy with this name already exists.';
      }
      if (recordType == 'condition') {
        return 'A condition with this name already exists.';
      }
      return error.message.isNotEmpty
          ? error.message
          : 'A $recordType with this name already exists.';
    }
    if (error.error == ProfileRepositoryError.invalidInput) {
      return 'Please check the entered values and try again.';
    }
    return error.message;
  }
  return 'Could not save this $recordType. Your entries are still here; try again.';
}
