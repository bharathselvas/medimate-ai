import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../data/safety_assessment.dart';
import '../providers.dart';

class SafetyScreen extends ConsumerWidget {
  const SafetyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assessment = ref.watch(safetyAssessmentProvider);
    final appBar = AppBar(
      title: const Text('Medication safety'),
      actions: [
        IconButton(
          tooltip: 'Check again',
          onPressed: assessment.isLoading
              ? null
              : () => ref.invalidate(safetyAssessmentProvider),
          icon: const Icon(Icons.refresh),
        ),
      ],
    );
    if (assessment.isLoading) {
      return Scaffold(
        appBar: appBar,
        body: const LoadingView(label: 'Checking your medicines…'),
      );
    }
    final data = assessment.value;
    if (assessment.hasError || data == null) {
      return Scaffold(
        appBar: appBar,
        body: ErrorView(
          message: 'We couldn’t check your medicines right now.',
          onRetry: () => ref.invalidate(safetyAssessmentProvider),
        ),
      );
    }
    return Scaffold(
      appBar: appBar,
      body: _SafetyDashboard(
        assessment: data,
        onRefresh: () async => ref.invalidate(safetyAssessmentProvider),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tones
// ---------------------------------------------------------------------------

enum _Tone { good, warning, info, neutral }

class _ToneColors {
  const _ToneColors(this.background, this.foreground);
  final Color background;
  final Color foreground;

  static _ToneColors of(BuildContext context, _Tone tone) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    return switch (tone) {
      _Tone.good =>
        dark
            ? const _ToneColors(Color(0xFF123B35), Color(0xFF8FE0CF))
            : const _ToneColors(Color(0xFFDEF4EF), Color(0xFF14756C)),
      _Tone.warning =>
        dark
            ? const _ToneColors(Color(0xFF45300C), Color(0xFFFFC97A))
            : const _ToneColors(Color(0xFFFFF1D7), Color(0xFF9A5500)),
      _Tone.info =>
        dark
            ? const _ToneColors(Color(0xFF12383B), Color(0xFF9EDCDD))
            : const _ToneColors(Color(0xFFE3F3F2), Color(0xFF0B6D6F)),
      _Tone.neutral => _ToneColors(
        colors.surfaceContainerHigh,
        colors.onSurfaceVariant,
      ),
    };
  }
}

// ---------------------------------------------------------------------------
// Dashboard
// ---------------------------------------------------------------------------

class _SafetyDashboard extends StatelessWidget {
  const _SafetyDashboard({required this.assessment, required this.onRefresh});

  final SafetyAssessment assessment;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final hasMedicines = (assessment.activeMedicationCount ?? 0) > 0;
    final unresolved = assessment.unresolvedMedicationIdentities;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: RefreshIndicator(
          onRefresh: onRefresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              _SummaryCard(assessment: assessment),
              if (assessment.findingCount > 0) ...[
                const _SectionTitle(
                  'To review',
                  subtitle: 'Talk to your pharmacist before changing anything.',
                ),
                for (final finding in assessment.allergyFindings)
                  _AllergyFindingCard(finding: finding),
                for (final finding in assessment.duplicateFindings)
                  _DuplicateFindingCard(finding: finding),
                for (final finding
                    in assessment.interactionFindings ??
                        const <DrugInteractionFinding>[])
                  _InteractionFindingCard(finding: finding),
              ],
              if (unresolved.isNotEmpty) ...[
                _SectionTitle(
                  'Needs your help',
                  subtitle: unresolved.length == 1
                      ? 'This medicine isn’t matched to a known medicine, so '
                            'it can’t be checked yet.'
                      : 'These medicines aren’t matched to a known medicine, '
                            'so they can’t be checked yet.',
                ),
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < unresolved.length; i++) ...[
                        if (i > 0) const Divider(height: 1, indent: 72),
                        _UnresolvedMedicineTile(unresolved: unresolved[i]),
                      ],
                    ],
                  ),
                ),
              ],
              _SectionTitle(
                hasMedicines ? 'What we check' : 'What we’ll check',
              ),
              _ChecksCard(assessment: assessment),
              const SizedBox(height: 20),
              const _QuickActions(),
              const SizedBox(height: 20),
              const _Disclaimer(),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Summary
// ---------------------------------------------------------------------------

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.assessment});

  final SafetyAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final medicineCount = assessment.activeMedicationCount ?? 0;
    final findings = assessment.findingCount;
    final unresolved = assessment.unresolvedMedicationIdentities.length;
    final checked = medicineCount - unresolved;

    final (tone, icon, title, body) = switch (null) {
      _ when medicineCount == 0 => (
        _Tone.info,
        Icons.medication_outlined,
        'No medicines to check yet',
        'Add the medicines you take and we’ll look for allergy matches and '
            'repeated ingredients.',
      ),
      _ when findings > 0 => (
        _Tone.warning,
        Icons.warning_amber_rounded,
        findings == 1 ? '1 thing to review' : '$findings things to review',
        'We found something in your records worth asking your pharmacist '
            'or doctor about.',
      ),
      _ when checked <= 0 => (
        _Tone.neutral,
        Icons.help_outline_rounded,
        'Your medicines can’t be checked yet',
        'Match each medicine to a known medicine below so we can include it.',
      ),
      _ when unresolved > 0 => (
        _Tone.info,
        Icons.fact_check_outlined,
        '$checked of $medicineCount medicines checked',
        'Nothing flagged so far. Match the other $unresolved to include '
            '${unresolved == 1 ? 'it' : 'them'} in the check.',
      ),
      _ => (
        _Tone.good,
        Icons.verified_outlined,
        'Nothing flagged in your records',
        'No allergy matches or repeated ingredients found. Drug interactions '
            'are not covered by this check.',
      ),
    };
    final colors = _ToneColors.of(context, tone);
    final text = Theme.of(context).textTheme;

    return Card(
      key: const Key('safety-summary'),
      color: colors.background,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: colors.foreground.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: colors.foreground, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: text.titleLarge?.copyWith(
                          color: colors.foreground,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        body,
                        style: text.bodyMedium?.copyWith(
                          color: colors.foreground,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (medicineCount == 0) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => context.push('/medicines/new'),
                icon: const Icon(Icons.add),
                label: const Text('Add a medicine'),
              ),
            ] else ...[
              const SizedBox(height: 14),
              Divider(color: colors.foreground.withValues(alpha: 0.15)),
              const SizedBox(height: 6),
              Text(
                [
                  '$medicineCount active '
                      '${medicineCount == 1 ? 'medicine' : 'medicines'}',
                  if (assessment.assessmentTimestamp case final at?)
                    'Updated ${_friendlyTime(context, at)}',
                ].join('  ·  '),
                key: const Key('safety-assessed-at'),
                style: text.labelMedium?.copyWith(
                  color: colors.foreground.withValues(alpha: 0.85),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Findings
// ---------------------------------------------------------------------------

class _FindingCard extends StatelessWidget {
  const _FindingCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.medicines,
    this.badge,
    this.source,
  });

  final IconData icon;
  final String title;
  final String body;
  final List<SafetyMedicationReference> medicines;
  final String? badge;
  final List<String>? source;

  @override
  Widget build(BuildContext context) {
    final tone = _ToneColors.of(context, _Tone.warning);
    final text = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _IconBubble(icon: icon, colors: tone),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (badge case final value?) ...[
                        const SizedBox(height: 4),
                        _Chip(label: value, colors: tone),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        body,
                        style: text.bodyMedium?.copyWith(height: 1.35),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (medicines.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final medicine in medicines)
                    ActionChip(
                      avatar: const Icon(Icons.medication_outlined, size: 18),
                      label: Text(
                        medicine.strength == null
                            ? medicine.name
                            : '${medicine.name} ${medicine.strength}',
                      ),
                      tooltip: 'Open ${medicine.name}',
                      onPressed: () =>
                          context.push('/medicines/${medicine.id}'),
                    ),
                ],
              ),
            ],
            if (source != null && source!.isNotEmpty)
              Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: Text('Where this comes from', style: text.labelLarge),
                  children: [
                    for (final line in source!)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: SelectableText(line, style: text.bodySmall),
                      ),
                  ],
                ),
              )
            else
              const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _AllergyFindingCard extends StatelessWidget {
  const _AllergyFindingCard({required this.finding});

  final AllergyConflictFinding finding;

  @override
  Widget build(BuildContext context) {
    final reaction = finding.reaction;
    final reactionText = reaction == null || reaction.trim().isEmpty
        ? ''
        : ' (reaction: $reaction)';
    return _FindingCard(
      icon: Icons.sick_outlined,
      title: 'Possible allergy: ${finding.ingredient.name}',
      body:
          'You listed an allergy to “${finding.description}”$reactionText. '
          '${finding.medication.name} contains ${finding.ingredient.name}. '
          'This is a name match, so please confirm with your pharmacist.',
      medicines: [finding.medication],
      source: [finding.message, ..._ingredientSource(finding.ingredient)],
    );
  }
}

class _DuplicateFindingCard extends StatelessWidget {
  const _DuplicateFindingCard({required this.finding});

  final DuplicateIngredientFinding finding;

  @override
  Widget build(BuildContext context) => _FindingCard(
    icon: Icons.content_copy_rounded,
    title: 'Same ingredient twice: ${finding.ingredient.name}',
    body:
        'These ${finding.medications.length} medicines all contain '
        '${finding.ingredient.name}. Taking them together could mean taking '
        'more than intended.',
    medicines: finding.medications,
    source: [finding.message, ..._ingredientSource(finding.ingredient)],
  );
}

class _InteractionFindingCard extends StatelessWidget {
  const _InteractionFindingCard({required this.finding});

  final DrugInteractionFinding finding;

  @override
  Widget build(BuildContext context) => _FindingCard(
    icon: Icons.compare_arrows_rounded,
    title:
        '${finding.ingredientA.canonicalName} + '
        '${finding.ingredientB.canonicalName}',
    badge: finding.severity == null ? null : '${finding.severity} severity',
    body:
        finding.description ??
        'These two ingredients have a recorded interaction.',
    medicines: const [],
    source: [
      'Provider: ${finding.providerKey} (version ${finding.datasetVersion})',
      'Record: ${finding.providerRecordId}',
      finding.sourceReferenceUrl,
    ],
  );
}

List<String> _ingredientSource(IngredientReference ingredient) => [
  [
    if (ingredient.providerKey case final key?) key.toUpperCase(),
    'ingredient ${ingredient.identifier}',
    if (ingredient.providerVersion case final version?) 'version $version',
  ].join(' · '),
  ingredient.sourceUrl,
];

// ---------------------------------------------------------------------------
// Unresolved medicines
// ---------------------------------------------------------------------------

class _UnresolvedMedicineTile extends StatelessWidget {
  const _UnresolvedMedicineTile({required this.unresolved});

  final UnresolvedMedicationIdentity unresolved;

  @override
  Widget build(BuildContext context) {
    final medicine = unresolved.medication;
    final reason = unresolved.status == 'stale'
        ? 'Details changed — match again'
        : 'Not matched yet';
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      leading: _IconBubble(
        icon: Icons.help_outline_rounded,
        colors: _ToneColors.of(context, _Tone.neutral),
      ),
      title: Text(
        medicine.strength == null
            ? medicine.name
            : '${medicine.name} ${medicine.strength}',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(reason),
      trailing: FilledButton.tonal(
        onPressed: () => context.push('/medicines/${medicine.id}'),
        child: const Text('Match'),
      ),
      onTap: () => context.push('/medicines/${medicine.id}'),
    );
  }
}

// ---------------------------------------------------------------------------
// What we check
// ---------------------------------------------------------------------------

class _CheckInfo {
  const _CheckInfo({
    required this.icon,
    required this.title,
    required this.summary,
    required this.tone,
    required this.statusLabel,
    required this.detail,
    this.actionLabel,
    this.actionRoute,
  });

  final IconData icon;
  final String title;
  final String summary;
  final _Tone tone;
  final String statusLabel;
  final String detail;
  final String? actionLabel;
  final String? actionRoute;
}

class _ChecksCard extends StatelessWidget {
  const _ChecksCard({required this.assessment});

  final SafetyAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final checks = _buildChecks(assessment);
    return Card(
      child: Column(
        children: [
          for (var i = 0; i < checks.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 72),
            _CheckRow(info: checks[i]),
          ],
        ],
      ),
    );
  }
}

List<_CheckInfo> _buildChecks(SafetyAssessment assessment) {
  final noMedicines = (assessment.activeMedicationCount ?? 0) == 0;
  final allergyCount = assessment.unresolvedAllergyMappings.length;

  SafetyCheckResult? result(String name) {
    for (final item in assessment.checkResults) {
      if (item.check == name) return item;
    }
    return null;
  }

  (_Tone, String) status(String? value) => switch (value) {
    'performed' => (_Tone.good, 'Checked'),
    'partial' => (_Tone.warning, 'Partly checked'),
    _ => (_Tone.neutral, 'Not checked'),
  };

  final allergy = result('allergy_conflict_detection');
  final duplicate = result('duplicate_ingredient_detection');
  final interaction = result('drug_drug_interaction_check');

  final (allergyTone, allergyStatus) = status(allergy?.status);
  final (duplicateTone, duplicateStatus) = status(duplicate?.status);

  final allergyFound = assessment.allergyFindings.length;
  final duplicateFound = assessment.duplicateFindings.length;

  return [
    _CheckInfo(
      icon: Icons.sick_outlined,
      title: 'Allergies',
      tone: allergyFound > 0
          ? _Tone.warning
          : allergyCount == 0
          ? _Tone.neutral
          : allergyTone,
      statusLabel: allergyFound > 0
          ? '$allergyFound found'
          : allergyCount == 0
          ? 'No allergies saved'
          : allergyStatus,
      summary: allergyCount == 0
          ? 'Add your allergies so we can compare them with your medicines.'
          : noMedicines
          ? 'We’ll compare your $allergyCount saved '
                '${allergyCount == 1 ? 'allergy' : 'allergies'} with your '
                'medicines.'
          : allergyFound > 0
          ? 'A saved allergy matches an ingredient in your medicines.'
          : allergy?.status == 'unavailable'
          ? 'Match your medicines first so we can compare them with your '
                '${allergyCount == 1 ? 'allergy' : 'allergies'}.'
          : 'No name matches between your $allergyCount saved '
                '${allergyCount == 1 ? 'allergy' : 'allergies'} and your '
                'medicines.',
      detail:
          allergy?.message ??
          'Allergies are compared with medicine ingredients by name.',
      actionLabel: allergyCount == 0 ? 'Add allergies' : 'Edit allergies',
      actionRoute: '/profile',
    ),
    _CheckInfo(
      icon: Icons.content_copy_rounded,
      title: 'Repeated ingredients',
      tone: duplicateFound > 0 ? _Tone.warning : duplicateTone,
      statusLabel: duplicateFound > 0
          ? '$duplicateFound found'
          : duplicateStatus,
      summary: noMedicines
          ? 'We’ll spot when two medicines contain the same ingredient.'
          : duplicateFound > 0
          ? 'Some medicines share the same active ingredient.'
          : duplicate?.status == 'unavailable'
          ? 'Match your medicines to known medicines to run this check.'
          : 'None of your matched medicines share an active ingredient.',
      detail:
          duplicate?.message ??
          'Compares the active ingredients of your matched medicines.',
    ),
    _CheckInfo(
      icon: Icons.compare_arrows_rounded,
      title: 'Drug interactions',
      tone: (assessment.interactionFindings?.isNotEmpty ?? false)
          ? _Tone.warning
          : _Tone.neutral,
      statusLabel: interaction?.status == 'unavailable' || interaction == null
          ? 'Not available'
          : status(interaction.status).$2,
      summary:
          'Not included in this app yet. Ask your pharmacist whether your '
          'medicines are safe to take together.',
      detail:
          interaction?.message ??
          'No verified drug-interaction dataset is available in this app.',
    ),
  ];
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.info});

  final _CheckInfo info;

  @override
  Widget build(BuildContext context) {
    final colors = _ToneColors.of(context, info.tone);
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: () => _showDetail(context),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _IconBubble(icon: info.icon, colors: colors),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          info.title,
                          style: text.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      _Chip(label: info.statusLabel, colors: colors),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    info.summary,
                    style: text.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                  if (info.actionLabel case final label?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TextButton(
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => context.go(info.actionRoute!),
                        child: Text(label),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showDetail(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(info.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Text(info.summary),
              const SizedBox(height: 12),
              Text(
                'How this works',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              Text(
                info.detail,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Actions and footer
// ---------------------------------------------------------------------------

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: FilledButton.tonalIcon(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
          onPressed: () => context.go('/assistant'),
          icon: const Icon(Icons.chat_bubble_outline),
          label: const Text('Ask AI'),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
          onPressed: () => context.go('/profile'),
          icon: const Icon(Icons.sick_outlined),
          label: const Text('My allergies'),
        ),
      ),
    ],
  );
}

class _Disclaimer extends StatelessWidget {
  const _Disclaimer();

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 18, color: muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'For information only — not medical advice. A clear result does '
            'not mean your medicines are safe together. Always check with '
            'your doctor or pharmacist before making changes.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: muted, height: 1.4),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Small building blocks
// ---------------------------------------------------------------------------

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (subtitle case final value?) ...[
          const SizedBox(height: 2),
          Text(
            value,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    ),
  );
}

class _IconBubble extends StatelessWidget {
  const _IconBubble({required this.icon, required this.colors});

  final IconData icon;
  final _ToneColors colors;

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(color: colors.background, shape: BoxShape.circle),
    child: Icon(icon, color: colors.foreground, size: 22),
  );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.colors});

  final String label;
  final _ToneColors colors;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: colors.background,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall
          ?.copyWith(color: colors.foreground, fontWeight: FontWeight.w700),
    ),
  );
}

String _friendlyTime(BuildContext context, DateTime timestamp) {
  final local = timestamp.toLocal();
  final now = DateTime.now();
  final time = TimeOfDay.fromDateTime(local).format(context);
  final sameDay =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  if (sameDay) return 'today at $time';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${local.day} ${months[local.month - 1]} at $time';
}
