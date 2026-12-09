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
    if (assessment.isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Safety review')),
        body: LoadingView(
          label: assessment.hasValue
              ? 'Updating local review; previous data is hidden'
              : 'Reviewing local medicine records',
        ),
      );
    }
    if (assessment.hasError) {
      return Scaffold(
        appBar: AppBar(title: const Text('Safety review')),
        body: ErrorView(
          message: 'Could not review local medicine records.',
          onRetry: () => ref.invalidate(safetyAssessmentProvider),
        ),
      );
    }
    final data = assessment.value;
    if (data == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Safety review')),
        body: ErrorView(
          message: 'No safety assessment response is available.',
          onRetry: () => ref.invalidate(safetyAssessmentProvider),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Medication safety')),
      body: _SafetyDashboard(
        assessment: data,
        onRefresh: () async => ref.invalidate(safetyAssessmentProvider),
      ),
    );
  }
}

class _SafetyDashboard extends StatelessWidget {
  const _SafetyDashboard({required this.assessment, required this.onRefresh});

  final SafetyAssessment assessment;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1000),
      child: RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 36),
          children: [
            _AssessmentOverview(assessment: assessment),
            if (assessment.activeMedicationCount == 0) ...[
              const SizedBox(height: 12),
              const _InformationCard(
                icon: Icons.medication_outlined,
                message:
                    'No active medicines were included in this assessment.',
              ),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _MetricCard(
                  label: 'Findings',
                  value: assessment.findingCount,
                  icon: Icons.flag_outlined,
                ),
                _MetricCard(
                  label: 'Unresolved records',
                  value: assessment.unresolvedCount,
                  icon: Icons.help_outline,
                ),
                _MetricCard(
                  label: 'Checks performed or partial',
                  value: assessment.checksPerformed.length,
                  icon: Icons.fact_check_outlined,
                ),
                _MetricCard(
                  label: 'Checks unavailable',
                  value: assessment.checksUnavailable.length,
                  icon: Icons.cloud_off_outlined,
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (assessment.findingCount == 0)
              _NoFindingsSummary(assessment: assessment),
            const SizedBox(height: 18),
            SectionHeading('Medication interaction checking'),
            const SizedBox(height: 8),
            _InteractionAvailabilityCard(assessment: assessment),
            if (assessment.interactionFindings?.isNotEmpty ?? false)
              for (final finding in assessment.interactionFindings!)
                _InteractionFindingCard(finding: finding),
            if (assessment.interactionProviders.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final provider in assessment.interactionProviders)
                _ProviderCard(provider: provider),
            ],
            const SizedBox(height: 18),
            SectionHeading('Duplicate active ingredients'),
            const SizedBox(height: 8),
            if (assessment.duplicateFindings.isEmpty)
              _NoFindingCard(
                check: 'duplicate_ingredient_detection',
                assessment: assessment,
              )
            else
              for (final finding in assessment.duplicateFindings)
                _DuplicateFindingCard(finding: finding),
            const SizedBox(height: 20),
            SectionHeading('Allergy screening'),
            const SizedBox(height: 8),
            const _InformationCard(
              icon: Icons.info_outline,
              message:
                  'This review compares recorded allergy names only against '
                  'explicitly reviewed RxNorm ingredients. Exact name matches '
                  'are possible matches, not a verified allergy assessment. '
                  'Unmatched or missing entries do not rule out allergy risk.',
            ),
            const SizedBox(height: 8),
            if (assessment.allergyFindings.isEmpty)
              _NoFindingCard(
                check: 'allergy_conflict_detection',
                assessment: assessment,
              )
            else
              for (final finding in assessment.allergyFindings)
                _AllergyFindingCard(finding: finding),
            if (assessment.unresolvedMedicationIdentities.isNotEmpty ||
                assessment.unresolvedAllergyMappings.isNotEmpty) ...[
              const SizedBox(height: 20),
              SectionHeading('Unresolved identities'),
              const SizedBox(height: 8),
              const _InformationCard(
                icon: Icons.help_outline,
                message:
                    'These records were not confidently matched to a verified '
                    'ingredient identity. Checks that depend on identity may '
                    'be incomplete. Unresolved records are not considered safe.',
              ),
              for (final unresolved
                  in assessment.unresolvedMedicationIdentities)
                _UnresolvedMedicationCard(unresolved: unresolved),
              for (final unresolved in assessment.unresolvedAllergyMappings)
                _UnresolvedAllergyCard(unresolved: unresolved),
            ],
            const SizedBox(height: 20),
            SectionHeading('Check results'),
            const SizedBox(height: 8),
            if (assessment.checkResults.isEmpty)
              const _InformationCard(
                icon: Icons.info_outline,
                message: 'No per-check result details are available for this local review.',
              )
            else
              for (final result in assessment.checkResults)
                _CheckResultCard(result: result),
            if (assessment.checksUnavailable.isNotEmpty) ...[
              const SizedBox(height: 12),
              SectionHeading('Unavailable checks'),
              const SizedBox(height: 8),
              for (final check in assessment.checksUnavailable)
                _UnavailableCheckCard(check: check),
            ],
            const SizedBox(height: 22),
            const _InformationCard(
              icon: Icons.health_and_safety_outlined,
              message:
                  'This dashboard is informational, not a diagnosis or '
                  'medical clearance. Do not start, stop, or change medicines '
                  'based on this assessment alone. Discuss concerns with a '
                  'doctor or pharmacist.',
            ),
          ],
        ),
      ),
    ),
  );
}

class _AssessmentOverview extends StatelessWidget {
  const _AssessmentOverview({required this.assessment});

  final SafetyAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.health_and_safety_outlined,
                  color: colors.onSurface,
                  size: 26,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Assessment status',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                StatusPill(label: assessment.assessmentStatus),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Last assessed: ${_formatTimestamp(assessment.assessmentTimestamp)}',
              key: const Key('safety-assessed-at'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            if (assessment.activeMedicationCount case final count?)
              Text(
                '$count active ${count == 1 ? 'medicine' : 'medicines'} '
                'assessed',
              ),
            if (assessment.message.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                assessment.message,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final int value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 148,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$value', style: Theme.of(context).textTheme.titleLarge),
                  Text(label, style: Theme.of(context).textTheme.labelSmall),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _NoFindingsSummary extends StatelessWidget {
  const _NoFindingsSummary({required this.assessment});

  final SafetyAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final performed = assessment.checksPerformed.isNotEmpty;
    return _InformationCard(
      icon: Icons.info_outline,
      message: performed
          ? 'No findings were identified by checks reported as performed or '
                'partial. '
                'This does not establish that all medicines are safe; some '
                'checks may be partial, unavailable, or incomplete.'
          : 'No findings were returned, and no checks were reported as '
                'performed. This is not evidence that medicines are safe.',
    );
  }
}

class _NoFindingCard extends StatelessWidget {
  const _NoFindingCard({required this.check, required this.assessment});

  final String check;
  final SafetyAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final result = _checkResult(assessment, check);
    final checkWasPerformed = assessment.checksPerformed.contains(check);
    final message = result != null
        ? '${result.message} This result is not medical clearance.'
        : checkWasPerformed
        ? 'No finding of this type was returned by the reported check. This '
              'does not establish that all medicines are safe.'
        : 'No finding was returned, but this check was not reported as '
              'performed. No conclusion about safety can be drawn.';
    return _InformationCard(icon: Icons.info_outline, message: message);
  }
}

class _DuplicateFindingCard extends StatelessWidget {
  const _DuplicateFindingCard({required this.finding});

  final DuplicateIngredientFinding finding;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            finding.findingType,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 6),
          Text(
            finding.ingredient.name,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final medication in finding.medications)
            _MedicationReferenceTile(medication: medication),
          const SizedBox(height: 8),
          Text(finding.message),
          const SizedBox(height: 10),
          _IngredientProvenance(ingredient: finding.ingredient),
        ],
      ),
    ),
  );
}

class _AllergyFindingCard extends StatelessWidget {
  const _AllergyFindingCard({required this.finding});

  final AllergyConflictFinding finding;

  @override
  Widget build(BuildContext context) {
    final reaction = finding.reaction;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              finding.findingType,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Text(
              '${finding.description} · ${finding.ingredient.name}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (reaction != null && reaction.isNotEmpty)
              Text('Recorded reaction: $reaction'),
            _MedicationReferenceTile(medication: finding.medication),
            const SizedBox(height: 8),
            Text(finding.message),
            const SizedBox(height: 10),
            _IngredientProvenance(ingredient: finding.ingredient),
          ],
        ),
      ),
    );
  }
}

class _MedicationReferenceTile extends StatelessWidget {
  const _MedicationReferenceTile({required this.medication});

  final SafetyMedicationReference medication;

  @override
  Widget build(BuildContext context) {
    final strength = medication.strength;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.medication_outlined),
      title: Text(medication.name),
      subtitle: strength == null ? null : Text(strength),
      trailing: IconButton(
        tooltip: 'Open ${medication.name} details',
        onPressed: () => context.push('/medicines/${medication.id}'),
        icon: const Icon(Icons.open_in_new),
      ),
    );
  }
}

class _IngredientProvenance extends StatelessWidget {
  const _IngredientProvenance({required this.ingredient});

  final IngredientReference ingredient;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (ingredient.providerKey case final value?)
        Text('Identity provider: $value'),
      Text('Provider identifier: ${ingredient.identifier}'),
      if (ingredient.providerVersion case final value?)
        Text('Provider version: $value'),
      SelectableText(
        ingredient.sourceUrl,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    ],
  );
}

class _UnresolvedMedicationCard extends StatelessWidget {
  const _UnresolvedMedicationCard({required this.unresolved});

  final UnresolvedMedicationIdentity unresolved;

  @override
  Widget build(BuildContext context) {
    final medication = unresolved.medication;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.help_outline),
        title: Text(medication.name),
        subtitle: Text(
          'Status: ${unresolved.status} · Reason: ${unresolved.reason}\n'
          'This medicine was not matched to a verified ingredient.',
        ),
        isThreeLine: true,
        trailing: IconButton(
          tooltip: 'Review ${medication.name} identity',
          onPressed: () => context.push('/medicines/${medication.id}'),
          icon: const Icon(Icons.open_in_new),
        ),
      ),
    );
  }
}

class _UnresolvedAllergyCard extends StatelessWidget {
  const _UnresolvedAllergyCard({required this.unresolved});

  final UnresolvedAllergyMapping unresolved;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.help_outline),
      title: Text(unresolved.description),
      subtitle: Text(
        'Status: ${unresolved.status} · Reason: ${unresolved.reason}\n'
        'This allergy could not be matched to a verified identity.',
      ),
      isThreeLine: true,
    ),
  );
}

class _InteractionAvailabilityCard extends StatelessWidget {
  const _InteractionAvailabilityCard({required this.assessment});

  final SafetyAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final status = assessment.interactionStatus;
    final providerUnavailable = assessment.interactionProviders.any(
      (provider) =>
          provider.role == 'interactions' && provider.status == 'unavailable',
    );
    final resultUnavailable =
        _checkResult(assessment, 'drug_drug_interaction_check')?.status ==
        'unavailable';
    final unavailable =
        status == 'unavailable' || providerUnavailable || resultUnavailable;
    final colors = Theme.of(context).colorScheme;
    final background = unavailable ? colors.errorContainer : colors.surface;
    final foreground = unavailable ? colors.onErrorContainer : colors.onSurface;
    final heading = unavailable
        ? 'Interaction checking unavailable'
        : switch (status) {
            'records_found' => 'Interaction records returned',
            'no_verified_record' => 'No verified interaction record returned',
            'unresolved' =>
              'Interaction check incomplete: identities unresolved',
            _ => 'Interaction check status: $status',
          };
    final explanation = unavailable
        ? 'The app cannot currently verify medication-to-medication '
              'interactions. An empty interaction list is not a no-interactions '
              'result and does not mean this combination is safe.'
        : switch (status) {
            'records_found' =>
              'The available terminology returned the records shown below. This is not a '
                  'complete clinical assessment.',
            'no_verified_record' =>
              'No verified record was returned by the available provider. '
                  'This does not rule out interactions or establish safety.',
            'unresolved' =>
              'One or more medicine identities could not be resolved for this '
                  'check. No safety conclusion can be drawn.',
            _ =>
              'This status is not a declaration that '
                  'the medicines are safe.',
          };
    return Card(
      color: background,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  unavailable ? Icons.cloud_off_outlined : Icons.info_outline,
                  color: foreground,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    heading,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: foreground),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('Local status: $status', style: TextStyle(color: foreground)),
            const SizedBox(height: 6),
            Text(explanation, style: TextStyle(color: foreground)),
          ],
        ),
      ),
    );
  }
}

class _InteractionFindingCard extends StatelessWidget {
  const _InteractionFindingCard({required this.finding});

  final DrugInteractionFinding finding;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (finding.severity case final severity?)
            Text('Severity: $severity'),
          Text(
            '${finding.ingredientA.canonicalName} · '
            '${finding.ingredientB.canonicalName}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (finding.description case final description?) Text(description),
          Text('Provider: ${finding.providerKey}'),
          Text('Dataset version: ${finding.datasetVersion}'),
          Text('Provider record: ${finding.providerRecordId}'),
          if (finding.sourceLocator case final locator?)
            Text('Source locator: $locator'),
          SelectableText(
            finding.sourceReferenceUrl,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Theme.of(context).colorScheme.primary),
          ),
        ],
      ),
    ),
  );
}

class _ProviderCard extends StatelessWidget {
  const _ProviderCard({required this.provider});

  final InteractionProviderStatus provider;

  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      leading: Icon(
        provider.status == 'available'
            ? Icons.storage_outlined
            : Icons.cloud_off_outlined,
      ),
      title: Text(provider.name.isEmpty ? 'Provider status' : provider.name),
      subtitle: Text(
        [
          if (provider.role case final value?) 'Role: $value',
          'Status: ${provider.status}',
        ].join(' · '),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        if (provider.providerKey case final value?)
          _MetadataLine(label: 'Provider key', value: value),
        if (provider.datasetName case final value?)
          _MetadataLine(label: 'Dataset', value: value),
        if (provider.datasetVersion case final value?)
          _MetadataLine(label: 'Dataset version', value: value),
        if (provider.jurisdiction case final value?)
          _MetadataLine(label: 'Jurisdiction', value: value),
        if (provider.coverageDescription case final value?)
          _MetadataLine(label: 'Coverage', value: value),
        if (provider.licenseSummary case final value?)
          _MetadataLine(label: 'License', value: value),
        if (provider.structuredInteractions case final value?)
          _MetadataLine(
            label: 'Structured interactions',
            value: value ? 'Yes' : 'No',
          ),
        if (provider.dataUpdatedAt case final value?)
          _MetadataLine(label: 'Data updated', value: _formatTimestamp(value)),
        if (provider.checkedAt case final value?)
          _MetadataLine(label: 'Checked', value: _formatTimestamp(value)),
        if (provider.errorCode case final value?)
          _MetadataLine(label: 'Provider error code', value: value),
        if (provider.accessUrl case final value?)
          _MetadataLine(label: 'Access URL', value: value),
        if (provider.documentationUrl case final value?)
          _MetadataLine(label: 'Documentation URL', value: value),
        if (provider.licenseUrl case final value?)
          _MetadataLine(label: 'License URL', value: value),
      ],
    ),
  );
}

class _MetadataLine extends StatelessWidget {
  const _MetadataLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 5),
    child: Align(
      alignment: Alignment.centerLeft,
      child: SelectableText('$label: $value'),
    ),
  );
}

class _CheckResultCard extends StatelessWidget {
  const _CheckResultCard({required this.result});

  final SafetyCheckResult result;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(
        result.status == 'unavailable'
            ? Icons.cloud_off_outlined
            : result.status == 'partial'
            ? Icons.pending_outlined
            : Icons.fact_check_outlined,
      ),
      title: Text(result.check),
      subtitle: Text('${result.status} · ${result.message}'),
      isThreeLine: true,
    ),
  );
}

class _UnavailableCheckCard extends StatelessWidget {
  const _UnavailableCheckCard({required this.check});

  final UnavailableCheck check;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.cloud_off_outlined),
      title: Text(check.check),
      subtitle: Text(
        check.errorCode == null
            ? check.reason
            : '${check.reason}\nError code: ${check.errorCode}',
      ),
      isThreeLine: check.errorCode != null,
    ),
  );
}

class _InformationCard extends StatelessWidget {
  const _InformationCard({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
    ),
  );
}

SafetyCheckResult? _checkResult(SafetyAssessment assessment, String name) {
  for (final result in assessment.checkResults) {
    if (result.check == name) return result;
  }
  return null;
}

String _formatTimestamp(DateTime? timestamp) {
  if (timestamp == null) return 'Unavailable';
  final local = timestamp.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.year}-$month-$day $hour:$minute (local time)';
}
