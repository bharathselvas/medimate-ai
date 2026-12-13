import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_providers.dart';
import 'data/knowledge_repository.dart';

final knowledgeRepositoryProvider = Provider<KnowledgeRepository>(
  (ref) => KnowledgeRepository(ref.watch(localDatabaseProvider.future)),
);

final knowledgeDocumentsProvider = FutureProvider<List<KnowledgeDocument>>(
  (ref) => ref.watch(knowledgeRepositoryProvider).documents(),
);
