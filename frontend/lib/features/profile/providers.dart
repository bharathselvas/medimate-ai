import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_providers.dart';
import 'data/profile_models.dart';
import 'data/profile_repository.dart';

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(ref.watch(localDatabaseProvider.future)),
);

final profileProvider = FutureProvider<HealthProfile?>(
  (ref) => ref.watch(profileRepositoryProvider).profile(),
);

final profileOverviewProvider = FutureProvider<ProfileOverview>((ref) async {
  return ref.watch(profileRepositoryProvider).load();
});

final profileTimezoneProvider = FutureProvider<String>((ref) async {
  final profile = await ref.watch(profileProvider.future);
  return profile?.timezone ?? 'UTC';
});
