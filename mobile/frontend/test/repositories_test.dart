import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/safety/data/safety_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'safety assessment reads local records and leaves interactions unavailable',
    () async {
      final directory = await Directory.systemTemp.createTemp('local-safety-');
      final database = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: '${directory.path}/safety.sqlite',
      );
      addTearDown(() async {
        await database.close();
        await directory.delete(recursive: true);
      });

      final assessment = await SafetyRepository(Future.value(database))
          .assessment();

      expect(assessment.assessmentStatus, 'no_active_medications');
      expect(assessment.activeMedicationCount, 0);
      expect(assessment.interactionStatus, 'unavailable');
      expect(
        assessment.interactionProviders.single.structuredInteractions,
        isFalse,
      );
      expect(
        assessment.checkResults
            .singleWhere((item) => item.check == 'drug_drug_interaction_check')
            .status,
        'unavailable',
      );
      expect(assessment.message, contains('No active medicine record'));
    },
  );
}
