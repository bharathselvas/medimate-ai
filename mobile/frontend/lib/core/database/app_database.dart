import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

const appDatabaseName = 'medimate_ai.db';
const appDatabaseVersion = 11;

class AppDatabase {
  AppDatabase._(this._database);

  final Database _database;

  static Future<AppDatabase> open({
    DatabaseFactory? factory,
    String? databasePath,
  }) async {
    final selectedFactory = factory ?? sqflite.databaseFactory;
    final resolvedPath =
        databasePath ??
        path.join(await selectedFactory.getDatabasesPath(), appDatabaseName);
    final database = await selectedFactory.openDatabase(
      resolvedPath,
      options: OpenDatabaseOptions(
        version: appDatabaseVersion,
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _createCurrentSchema,
        onUpgrade: _upgradeSchema,
      ),
    );
    return AppDatabase._(database);
  }

  Future<Database> get database async => _database;

  Future<T> transaction<T>(Future<T> Function(Transaction) action) =>
      _database.transaction(action);

  Future<void> close() => _database.close();

  static Future<void> _upgradeSchema(
    Database database,
    int oldVersion,
    int newVersion,
  ) async {
    for (var version = oldVersion + 1; version <= newVersion; version++) {
      switch (version) {
        case 1:
          await _createSchemaV1(database, version);
        case 2:
          await _createSchemaV2(database, version);
        case 3:
          await _createSchemaV3(database, version);
        case 4:
          await _createSchemaV4(database, version);
        case 5:
          await _createSchemaV5(database, version);
        case 6:
          await _createSchemaV6(database, version);
        case 7:
          await _createSchemaV7(database, version);
        case 8:
          await _createSchemaV8(database, version);
        case 9:
          await _createSchemaV9(database, version);
        case 10:
          await _createSchemaV10(database, version);
        case 11:
          await _createSchemaV11(database, version);
      }
    }
  }

  static Future<void> _createCurrentSchema(
    Database database,
    int version,
  ) async {
    await _createSchemaV1(database, version);
    if (version >= 2) {
      await _createSchemaV2(database, version);
    }
    if (version >= 3) {
      await _createSchemaV3(database, version);
    }
    if (version >= 4) {
      await _createSchemaV4(database, version);
    }
    if (version >= 5) {
      await _createSchemaV5(database, version);
    }
    if (version >= 6) {
      await _createSchemaV6(database, version);
    }
    if (version >= 7) {
      await _createSchemaV7(database, version);
    }
    if (version >= 8) {
      await _createSchemaV8(database, version);
    }
    if (version >= 9) {
      await _createSchemaV9(database, version);
    }
    if (version >= 10) {
      await _createSchemaV10(database, version);
    }
    if (version >= 11) {
      await _createSchemaV11(database, version);
    }
  }

  static Future<void> _createSchemaV1(Database database, int _) async {
    await database.execute('''
      CREATE TABLE profile (
        id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
        full_name TEXT,
        date_of_birth TEXT,
        sex TEXT,
        timezone TEXT NOT NULL DEFAULT 'UTC',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK (full_name IS NULL OR length(full_name) <= 200),
        CHECK (date_of_birth IS NULL OR length(date_of_birth) = 10),
        CHECK (sex IS NULL OR length(sex) <= 50),
        CHECK (length(timezone) BETWEEN 1 AND 64)
      )
    ''');
    await database.execute('''
      CREATE TABLE allergies (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL CHECK (
          length(trim(name)) BETWEEN 1 AND 200
        ),
        normalized_name TEXT NOT NULL UNIQUE,
        reaction TEXT CHECK (reaction IS NULL OR length(reaction) <= 500),
        severity TEXT CHECK (
          severity IS NULL OR severity IN ('mild', 'moderate', 'severe', 'unknown')
        ),
        notes TEXT CHECK (notes IS NULL OR length(notes) <= 5000),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await database.execute('''
      CREATE TABLE conditions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL CHECK (
          length(trim(name)) BETWEEN 1 AND 200
        ),
        normalized_name TEXT NOT NULL UNIQUE,
        notes TEXT CHECK (notes IS NULL OR length(notes) <= 5000),
        diagnosed_date TEXT CHECK (
          diagnosed_date IS NULL OR length(diagnosed_date) = 10
        ),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _createSchemaV2(Database database, int _) async {
    await database.execute('''
      CREATE TABLE medications (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        medicine_name TEXT NOT NULL CHECK (
          length(trim(medicine_name)) BETWEEN 1 AND 200
        ),
        generic_name TEXT CHECK (
          generic_name IS NULL OR length(trim(generic_name)) BETWEEN 1 AND 200
        ),
        active_ingredients TEXT CHECK (
          active_ingredients IS NULL OR length(active_ingredients) <= 100000
        ),
        strength TEXT CHECK (
          strength IS NULL OR length(trim(strength)) BETWEEN 1 AND 100
        ),
        dosage_milliunits INTEGER CHECK (
          dosage_milliunits IS NULL OR
          dosage_milliunits BETWEEN 1 AND 9999999999
        ),
        dosage_unit TEXT CHECK (
          dosage_unit IS NULL OR length(trim(dosage_unit)) BETWEEN 1 AND 50
        ),
        route TEXT CHECK (
          route IS NULL OR route IN ('oral', 'topical', 'inhalation', 'injection', 'other')
        ),
        frequency TEXT CHECK (
          frequency IS NULL OR length(trim(frequency)) BETWEEN 1 AND 200
        ),
        instructions TEXT NOT NULL DEFAULT '' CHECK (length(instructions) <= 5000),
        start_date TEXT CHECK (
          start_date IS NULL OR (
            length(start_date) = 10 AND date(start_date) = start_date
          )
        ),
        end_date TEXT CHECK (
          end_date IS NULL OR (
            length(end_date) = 10 AND date(end_date) = end_date
          )
        ),
        status TEXT NOT NULL DEFAULT 'active' CHECK (
          status IN ('active', 'paused', 'completed', 'discontinued')
        ),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        discontinued_at TEXT,
        CHECK (
          start_date IS NULL OR end_date IS NULL OR end_date >= start_date
        ),
        CHECK (
          (status = 'discontinued' AND discontinued_at IS NOT NULL) OR
          (status != 'discontinued' AND discontinued_at IS NULL)
        )
      )
    ''');
    await database.execute(
      'CREATE INDEX ix_medications_status ON medications(status)',
    );
    await database.execute(
      'CREATE INDEX ix_medications_name ON medications(medicine_name COLLATE NOCASE)',
    );
    await database.execute(
      'CREATE INDEX ix_medications_generic_name ON medications(generic_name COLLATE NOCASE)',
    );
  }

  static Future<void> _createSchemaV3(Database database, int _) async {
    await database.execute('''
      CREATE TABLE schedules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        medication_id INTEGER NOT NULL REFERENCES medications(id) ON DELETE RESTRICT,
        scheduled_time TEXT NOT NULL CHECK (
          length(scheduled_time) = 8 AND
          scheduled_time GLOB '[0-2][0-9]:[0-5][0-9]:[0-5][0-9]' AND
          CAST(substr(scheduled_time, 1, 2) AS INTEGER) BETWEEN 0 AND 23
        ),
        dose_quantity_milliunits INTEGER NOT NULL CHECK (
          dose_quantity_milliunits BETWEEN 1 AND 9999999999
        ),
        dose_unit TEXT NOT NULL CHECK (
          length(trim(dose_unit)) BETWEEN 1 AND 50
        ),
        days_of_week INTEGER NOT NULL CHECK (days_of_week BETWEEN 1 AND 127),
        start_date TEXT NOT NULL CHECK (
          length(start_date) = 10 AND date(start_date) = start_date
        ),
        end_date TEXT CHECK (
          end_date IS NULL OR (
            length(end_date) = 10 AND date(end_date) = end_date
          )
        ),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK (end_date IS NULL OR end_date >= start_date),
        UNIQUE (id, medication_id)
      )
    ''');
    await database.execute(
      'CREATE INDEX ix_schedules_medication_id ON schedules(medication_id, id)',
    );
    await database.execute('''
      CREATE TABLE dose_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        schedule_id INTEGER NOT NULL,
        medication_id INTEGER NOT NULL REFERENCES medications(id) ON DELETE RESTRICT,
        scheduled_at TEXT NOT NULL CHECK (
          length(scheduled_at) >= 20 AND substr(scheduled_at, -1) = 'Z'
        ),
        status TEXT NOT NULL DEFAULT 'scheduled' CHECK (
          status IN ('scheduled', 'taken', 'skipped', 'missed')
        ),
        actual_taken_at TEXT,
        notes TEXT CHECK (notes IS NULL OR length(notes) <= 5000),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK (actual_taken_at IS NULL OR status = 'taken'),
        FOREIGN KEY (schedule_id, medication_id)
          REFERENCES schedules(id, medication_id) ON DELETE RESTRICT,
        UNIQUE (schedule_id, scheduled_at)
      )
    ''');
    await database.execute(
      'CREATE INDEX ix_dose_events_medication_scheduled ON dose_events(medication_id, scheduled_at)',
    );
    await database.execute(
      'CREATE INDEX ix_dose_events_status_scheduled ON dose_events(status, scheduled_at)',
    );
  }

  static Future<void> _createSchemaV4(Database database, int _) async {
    await database.execute('''
      ALTER TABLE medications
      ADD COLUMN stock_unit TEXT CHECK (
        stock_unit IS NULL OR length(trim(stock_unit)) BETWEEN 1 AND 50
      )
    ''');
    await database.execute('''
      ALTER TABLE medications
      ADD COLUMN low_stock_threshold_milliunits INTEGER CHECK (
        low_stock_threshold_milliunits IS NULL OR
        low_stock_threshold_milliunits BETWEEN 0 AND 999999999999
      )
    ''');
    await database.execute('''
      CREATE TABLE stock_transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        medication_id INTEGER NOT NULL
          REFERENCES medications(id) ON DELETE RESTRICT,
        transaction_type TEXT NOT NULL CHECK (
          transaction_type IN (
            'initial', 'addition', 'dose_deduction', 'adjustment',
            'dose_reversal'
          )
        ),
        quantity_milliunits INTEGER NOT NULL CHECK (
          quantity_milliunits BETWEEN -999999999999 AND 999999999999
        ),
        unit TEXT NOT NULL CHECK (length(trim(unit)) BETWEEN 1 AND 50),
        reason TEXT CHECK (reason IS NULL OR length(reason) <= 1000),
        dose_event_id INTEGER
          REFERENCES dose_events(id) ON DELETE RESTRICT,
        reversal_of_id INTEGER
          REFERENCES stock_transactions(id) ON DELETE RESTRICT,
        created_at TEXT NOT NULL,
        CHECK (
          (transaction_type = 'adjustment' AND quantity_milliunits != 0) OR
          (transaction_type != 'adjustment' AND quantity_milliunits > 0)
        ),
        CHECK (
          transaction_type NOT IN ('dose_deduction', 'dose_reversal') OR
          dose_event_id IS NOT NULL
        ),
        CHECK (
          transaction_type != 'dose_reversal' OR reversal_of_id IS NOT NULL
        ),
        CHECK (
          reversal_of_id IS NULL OR transaction_type = 'dose_reversal'
        ),
        UNIQUE (reversal_of_id)
      )
    ''');
    await database.execute('''
      CREATE INDEX ix_stock_transactions_medication_created
      ON stock_transactions(medication_id, created_at, id)
    ''');
    await database.execute('''
      CREATE INDEX ix_stock_transactions_dose_event
      ON stock_transactions(dose_event_id)
    ''');
  }

  static Future<void> _createSchemaV5(Database database, int _) async {
    await database.execute('''
      CREATE TABLE prescriptions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        image_path TEXT NOT NULL CHECK (
          length(trim(image_path)) BETWEEN 1 AND 1000 AND
          substr(image_path, 1, 1) != '/' AND instr(image_path, '..') = 0
        ),
        original_filename TEXT NOT NULL CHECK (
          length(trim(original_filename)) BETWEEN 1 AND 255
        ),
        status TEXT NOT NULL DEFAULT 'pending_review' CHECK (
          status IN ('pending_review', 'reviewed', 'confirmed', 'rejected')
        ),
        extraction_status TEXT NOT NULL DEFAULT 'not_started' CHECK (
          extraction_status IN ('not_started', 'pending', 'completed', 'failed')
        ),
        extracted_text TEXT CHECK (
          extracted_text IS NULL OR length(extracted_text) <= 20000
        ),
        doctor_name TEXT CHECK (doctor_name IS NULL OR length(doctor_name) <= 200),
        prescription_date TEXT CHECK (
          prescription_date IS NULL OR (
            length(prescription_date) = 10 AND
            date(prescription_date) = prescription_date
          )
        ),
        healthcare_facility TEXT CHECK (
          healthcare_facility IS NULL OR length(healthcare_facility) <= 200
        ),
        ambiguous_fields TEXT NOT NULL DEFAULT '[]',
        notes TEXT CHECK (notes IS NULL OR length(notes) <= 5000),
        uploaded_at TEXT NOT NULL,
        processed_at TEXT,
        updated_at TEXT NOT NULL,
        archived_at TEXT
      )
    ''');
    await database.execute('''
      CREATE INDEX ix_prescriptions_status_uploaded
      ON prescriptions(status, uploaded_at DESC, id DESC)
    ''');
    await database.execute('''
      CREATE INDEX ix_prescriptions_archived_uploaded
      ON prescriptions(archived_at, uploaded_at DESC, id DESC)
    ''');
    await database.execute('''
      CREATE TABLE prescription_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        prescription_id INTEGER NOT NULL
          REFERENCES prescriptions(id) ON DELETE CASCADE,
        medicine_name TEXT CHECK (
          medicine_name IS NULL OR length(trim(medicine_name)) BETWEEN 1 AND 200
        ),
        generic_name TEXT CHECK (
          generic_name IS NULL OR length(trim(generic_name)) BETWEEN 1 AND 200
        ),
        active_ingredients TEXT,
        strength TEXT CHECK (strength IS NULL OR length(trim(strength)) <= 100),
        dosage TEXT CHECK (dosage IS NULL OR length(trim(dosage)) <= 200),
        dosage_unit TEXT CHECK (
          dosage_unit IS NULL OR length(trim(dosage_unit)) <= 100
        ),
        route TEXT CHECK (
          route IS NULL OR route IN ('oral', 'topical', 'inhalation', 'injection', 'other')
        ),
        frequency TEXT CHECK (
          frequency IS NULL OR length(trim(frequency)) <= 200
        ),
        duration_days INTEGER CHECK (
          duration_days IS NULL OR duration_days BETWEEN 1 AND 3650
        ),
        instructions TEXT CHECK (
          instructions IS NULL OR length(instructions) <= 5000
        ),
        ambiguous_fields TEXT NOT NULL DEFAULT '[]',
        extraction_confidence REAL CHECK (
          extraction_confidence IS NULL OR
          extraction_confidence BETWEEN 0 AND 1
        ),
        verification_status TEXT NOT NULL DEFAULT 'needs_review' CHECK (
          verification_status IN ('needs_review', 'verified', 'rejected')
        ),
        user_corrected INTEGER NOT NULL DEFAULT 0 CHECK (user_corrected IN (0, 1)),
        schedule_time TEXT CHECK (
          schedule_time IS NULL OR (
            length(schedule_time) = 8 AND
            schedule_time GLOB '[0-2][0-9]:[0-5][0-9]:[0-5][0-9]' AND
            CAST(substr(schedule_time, 1, 2) AS INTEGER) BETWEEN 0 AND 23
          )
        ),
        schedule_days INTEGER CHECK (
          schedule_days IS NULL OR schedule_days BETWEEN 1 AND 127
        ),
        medication_id INTEGER UNIQUE
          REFERENCES medications(id) ON DELETE RESTRICT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK (
          (schedule_time IS NULL AND schedule_days IS NULL) OR
          (schedule_time IS NOT NULL AND schedule_days IS NOT NULL)
        )
      )
    ''');
    await database.execute('''
      CREATE INDEX ix_prescription_items_prescription
      ON prescription_items(prescription_id, id)
    ''');
    await database.execute('''
      CREATE TRIGGER prevent_confirmed_prescription_delete
      BEFORE DELETE ON prescriptions
      WHEN EXISTS (
        SELECT 1 FROM prescription_items
        WHERE prescription_id = OLD.id AND medication_id IS NOT NULL
      )
      BEGIN
        SELECT RAISE(ABORT, 'confirmed prescription records cannot be deleted');
      END
    ''');
  }

  static Future<void> _createSchemaV6(Database database, int _) async {
    await database.execute('''
      ALTER TABLE prescriptions
      ADD COLUMN metadata_user_corrected INTEGER NOT NULL DEFAULT 0
      CHECK (metadata_user_corrected IN (0, 1))
    ''');
    await database.execute('''
      ALTER TABLE medications
      ADD COLUMN dosage_form TEXT CHECK (
        dosage_form IS NULL OR length(trim(dosage_form)) BETWEEN 1 AND 100
      )
    ''');
    await database.execute('''
      ALTER TABLE prescription_items
      ADD COLUMN dosage_form TEXT CHECK (
        dosage_form IS NULL OR length(trim(dosage_form)) BETWEEN 1 AND 100
      )
    ''');
  }

  static Future<void> _createSchemaV7(Database database, int _) async {
    await database.execute('''
      CREATE TABLE chat_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL CHECK (
          length(trim(title)) BETWEEN 1 AND 120
        ),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1))
      )
    ''');
    await database.execute('''
      CREATE INDEX ix_chat_sessions_active_updated
      ON chat_sessions(is_active, updated_at DESC, id DESC)
    ''');
    await database.execute('''
      CREATE TABLE chat_messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER NOT NULL
          REFERENCES chat_sessions(id) ON DELETE CASCADE,
        role TEXT NOT NULL CHECK (role IN ('user', 'assistant')),
        content TEXT NOT NULL CHECK (
          length(trim(content)) BETWEEN 1 AND 20000
        ),
        created_at TEXT NOT NULL,
        client_request_id TEXT,
        processing_status TEXT CHECK (
          processing_status IS NULL OR
          processing_status IN ('pending', 'completed', 'failed')
        ),
        metadata_json TEXT NOT NULL DEFAULT '{}',
        safety_notice TEXT CHECK (
          safety_notice IS NULL OR length(safety_notice) <= 500
        ),
        reply_to_message_id INTEGER UNIQUE
          REFERENCES chat_messages(id) ON DELETE CASCADE,
        UNIQUE (session_id, client_request_id),
        CHECK (
          (role = 'user' AND reply_to_message_id IS NULL AND
            processing_status IS NOT NULL AND
            processing_status IN ('pending', 'completed', 'failed')) OR
          (role = 'assistant' AND reply_to_message_id IS NOT NULL AND
            processing_status IS NULL)
        )
      )
    ''');
    await database.execute('''
      CREATE INDEX ix_chat_messages_session_order
      ON chat_messages(session_id, id)
    ''');
  }

  static Future<void> _createSchemaV8(Database database, int _) async {
    await database.execute('''
      CREATE TABLE knowledge_documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND 200),
        source_name TEXT NOT NULL CHECK (
          length(trim(source_name)) BETWEEN 1 AND 200
        ),
        source_url TEXT CHECK (
          source_url IS NULL OR length(trim(source_url)) <= 2000
        ),
        jurisdiction TEXT CHECK (
          jurisdiction IS NULL OR length(trim(jurisdiction)) <= 100
        ),
        publication_date TEXT CHECK (
          publication_date IS NULL OR length(publication_date) = 10
        ),
        license TEXT CHECK (license IS NULL OR length(trim(license)) <= 500),
        file_name TEXT NOT NULL CHECK (
          length(trim(file_name)) BETWEEN 1 AND 255
        ),
        content_text TEXT NOT NULL CHECK (length(trim(content_text)) > 0),
        content_hash TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await database.execute('''
      CREATE INDEX ix_knowledge_documents_updated
      ON knowledge_documents(updated_at DESC, id DESC)
    ''');
    await database.execute('''
      CREATE TABLE knowledge_chunks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        document_id INTEGER NOT NULL
          REFERENCES knowledge_documents(id) ON DELETE CASCADE,
        chunk_index INTEGER NOT NULL CHECK (chunk_index >= 0),
        heading TEXT CHECK (heading IS NULL OR length(heading) <= 500),
        content TEXT NOT NULL CHECK (length(trim(content)) > 0),
        created_at TEXT NOT NULL,
        UNIQUE (document_id, chunk_index)
      )
    ''');
    await database.execute('''
      CREATE INDEX ix_knowledge_chunks_document_order
      ON knowledge_chunks(document_id, chunk_index)
    ''');
  }

  static Future<void> _createSchemaV9(Database database, int _) async {
    await database.execute('''
      CREATE TABLE medication_identity_resolutions (
        medication_id INTEGER PRIMARY KEY
          REFERENCES medications(id) ON DELETE CASCADE,
        status TEXT NOT NULL CHECK (
          status IN ('resolved', 'ambiguous', 'unresolved', 'unavailable')
        ),
        original_medicine_name TEXT NOT NULL CHECK (
          length(trim(original_medicine_name)) BETWEEN 1 AND 200
        ),
        original_strength TEXT CHECK (
          original_strength IS NULL OR length(original_strength) <= 100
        ),
        original_dosage_form TEXT CHECK (
          original_dosage_form IS NULL OR length(original_dosage_form) <= 100
        ),
        original_route TEXT CHECK (
          original_route IS NULL OR length(original_route) <= 50
        ),
        result_json TEXT NOT NULL,
        resolved_at TEXT NOT NULL
      )
    ''');
    await database.execute('''
      CREATE INDEX ix_medication_identity_resolution_status
      ON medication_identity_resolutions(status, resolved_at DESC)
    ''');
    await database.execute('''
      CREATE TABLE rxnorm_lookup_cache (
        cache_key TEXT PRIMARY KEY CHECK (
          length(trim(cache_key)) BETWEEN 1 AND 1000
        ),
        response_json TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await database.execute(
      'CREATE INDEX ix_rxnorm_lookup_cache_expiry ON rxnorm_lookup_cache(expires_at)',
    );
  }

  static Future<void> _createSchemaV10(Database database, int _) async {
    final prescriptionItems = await database.rawQuery(
      "SELECT name FROM sqlite_master "
      "WHERE type = 'table' AND name = 'prescription_items'",
    );
    if (prescriptionItems.isEmpty) return;
    await database.execute('''
      ALTER TABLE prescription_items
      ADD COLUMN brand_name TEXT CHECK (
        brand_name IS NULL OR length(trim(brand_name)) <= 200
      )
    ''');
    await database.execute('''
      ALTER TABLE prescription_items
      ADD COLUMN duration_text TEXT CHECK (
        duration_text IS NULL OR length(trim(duration_text)) <= 200
      )
    ''');
    await database.execute('''
      ALTER TABLE prescription_items
      ADD COLUMN timing TEXT CHECK (
        timing IS NULL OR length(trim(timing)) <= 500
      )
    ''');
    await database.execute('''
      ALTER TABLE prescription_items
      ADD COLUMN food_instructions TEXT CHECK (
        food_instructions IS NULL OR length(trim(food_instructions)) <= 500
      )
    ''');
    await database.execute('''
      ALTER TABLE prescription_items
      ADD COLUMN route_text TEXT CHECK (
        route_text IS NULL OR length(trim(route_text)) <= 100
      )
    ''');
    await database.execute('''
      ALTER TABLE prescription_items
      ADD COLUMN source_text TEXT CHECK (
        source_text IS NULL OR length(source_text) <= 2000
      )
    ''');
  }

  static Future<void> _createSchemaV11(Database database, int _) async {
    final doseEvents = await database.rawQuery(
      "SELECT name FROM sqlite_master "
      "WHERE type = 'table' AND name = 'dose_events'",
    );
    if (doseEvents.isEmpty) return;
    await database.execute('''
      ALTER TABLE dose_events
      ADD COLUMN cancelled_at TEXT
    ''');
    await database.execute('''
      ALTER TABLE dose_events
      ADD COLUMN inventory_issue_code TEXT CHECK (
        inventory_issue_code IS NULL OR
        length(inventory_issue_code) BETWEEN 1 AND 100
      )
    ''');
    await database.execute('''
      CREATE TABLE dose_event_status_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        dose_event_id INTEGER NOT NULL
          REFERENCES dose_events(id) ON DELETE CASCADE,
        previous_status TEXT CHECK (
          previous_status IS NULL OR
          previous_status IN ('scheduled', 'taken', 'skipped', 'missed', 'cancelled')
        ),
        new_status TEXT NOT NULL CHECK (
          new_status IN ('scheduled', 'taken', 'skipped', 'missed', 'cancelled')
        ),
        source TEXT NOT NULL CHECK (
          source IN ('migration', 'generation', 'user', 'schedule_reconciliation')
        ),
        recorded_at TEXT NOT NULL
      )
    ''');
    final columns = {
      for (final row in await database.rawQuery(
        'PRAGMA table_info(dose_events)',
      ))
        row['name'],
    };
    if (columns.contains('status') && columns.contains('updated_at')) {
      await database.execute('''
        INSERT INTO dose_event_status_history (
          dose_event_id, previous_status, new_status, source, recorded_at
        )
        SELECT id, NULL, status, 'migration', updated_at
        FROM dose_events
      ''');
    }
    await database.execute('''
      CREATE INDEX ix_dose_event_status_history_event
      ON dose_event_status_history(dose_event_id, id)
    ''');
    if (columns.contains('scheduled_at')) {
      await database.execute('''
        CREATE INDEX ix_dose_events_cancelled_scheduled
        ON dose_events(cancelled_at, scheduled_at)
      ''');
    }
  }
}
