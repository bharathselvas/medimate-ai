import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_providers.dart';
import 'data/safety_assessment.dart';
import 'data/safety_repository.dart';

final safetyRepositoryProvider = Provider<SafetyRepository>(
  (ref) => SafetyRepository(ref.watch(localDatabaseProvider.future)),
);

final safetyAssessmentProvider = FutureProvider<SafetyAssessment>(
  (ref) => ref.watch(safetyRepositoryProvider).assessment(),
);
