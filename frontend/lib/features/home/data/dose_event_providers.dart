import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import 'dose_event_repository.dart';

final doseEventRepositoryProvider = Provider<DoseEventRepository>(
  (ref) => DoseEventRepository(ref.watch(localDatabaseProvider.future)),
);
