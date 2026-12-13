import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';
import 'demo_data_seeder.dart';

final localDatabaseProvider = FutureProvider<AppDatabase>((ref) async {
  final database = await AppDatabase.open();
  ref.onDispose(() => unawaited(database.close()));
  if (seedDemoDataOnLaunch) {
    try {
      await DemoDataSeeder(Future.value(database)).seedIfEmpty();
    } on Object catch (error, stackTrace) {
      debugPrint('Demo data seeding failed: $error\n$stackTrace');
    }
  }
  return database;
});
