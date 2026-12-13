import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/knowledge/data/knowledge_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory directory;
  late AppDatabase database;
  late KnowledgeRepository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('knowledge-test-');
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/knowledge.sqlite',
    );
    repository = KnowledgeRepository(Future.value(database));
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test(
    'imports Markdown and persists source metadata and indexed chunks',
    () async {
      final result = await _import(
        repository,
        fileName: 'pain-relief.md',
        text: '''
# Acetaminophen
Acetaminophen is used to relieve pain and reduce fever.

## Important information
Follow the product label and ask a pharmacist when unsure.
''',
        sourceName: 'Local reference',
        sourceUrl: 'https://example.org/acetaminophen',
        jurisdiction: 'United States',
        publicationDate: '2025-01-21',
        license: 'CC BY 4.0',
      );

      final documents = await repository.documents();
      expect(result.created, isTrue);
      expect(documents, hasLength(1));
      expect(documents.single.title, 'pain-relief');
      expect(documents.single.sourceName, 'Local reference');
      expect(documents.single.sourceUrl, 'https://example.org/acetaminophen');
      expect(documents.single.jurisdiction, 'United States');
      expect(documents.single.publicationDate, '2025-01-21');
      expect(documents.single.license, 'CC BY 4.0');
      expect(documents.single.chunkCount, 2);

      final db = await database.database;
      final chunks = await db.query('knowledge_chunks', orderBy: 'chunk_index');
      expect(chunks[0]['heading'], 'Acetaminophen');
      expect(chunks[0]['content'], contains('relieve pain'));
      expect(chunks[1]['heading'], 'Important information');
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'schema migration preserves version-seven app and chat records',
    () async {
      final oldPath = '${directory.path}/version-seven.sqlite';
      final oldDatabase = await databaseFactoryFfi.openDatabase(
        oldPath,
        options: OpenDatabaseOptions(
          version: 7,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE profile (id INTEGER PRIMARY KEY, full_name TEXT)',
            );
            await db.insert('profile', {'id': 1, 'full_name': 'Saved profile'});
            await db.execute(
              'CREATE TABLE medications (id INTEGER PRIMARY KEY, medicine_name TEXT)',
            );
            await db.insert('medications', {
              'id': 12,
              'medicine_name': 'Saved medication',
            });
            await db.execute('''
            CREATE TABLE chat_sessions (
              id INTEGER PRIMARY KEY,
              title TEXT,
              created_at TEXT,
              updated_at TEXT,
              is_active INTEGER
            )
          ''');
            await db.insert('chat_sessions', {
              'id': 4,
              'title': 'Saved chat',
              'created_at': '2026-01-01T00:00:00Z',
              'updated_at': '2026-01-01T00:00:00Z',
              'is_active': 1,
            });
            await db.execute('''
            CREATE TABLE chat_messages (
              id INTEGER PRIMARY KEY,
              session_id INTEGER,
              role TEXT,
              content TEXT
            )
          ''');
            await db.insert('chat_messages', {
              'id': 8,
              'session_id': 4,
              'role': 'user',
              'content': 'Saved message',
            });
          },
        ),
      );
      await oldDatabase.close();

      final upgraded = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: oldPath,
      );
      addTearDown(upgraded.close);
      final db = await upgraded.database;
      expect(await db.getVersion(), appDatabaseVersion);
      expect((await db.query('profile')).single['full_name'], 'Saved profile');
      expect(
        (await db.query('medications')).single['medicine_name'],
        'Saved medication',
      );
      expect((await db.query('chat_sessions')).single['title'], 'Saved chat');
      expect(
        (await db.query('chat_messages')).single['content'],
        'Saved message',
      );
      expect(await db.query('knowledge_documents'), isEmpty);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test('duplicate content does not create another local document', () async {
    final first = await _import(
      repository,
      fileName: 'first.txt',
      text: 'A medicine reference with stable content.',
    );
    final duplicate = await _import(
      repository,
      fileName: 'renamed.md',
      text: 'A medicine reference with stable content.',
      sourceName: 'Different metadata',
    );

    expect(first.created, isTrue);
    expect(duplicate.created, isFalse);
    expect(duplicate.documentId, first.documentId);
    expect(await repository.documents(), hasLength(1));
  });

  test(
    'rejects unsupported, empty, non-UTF8, and invalid source metadata',
    () async {
      await expectLater(
        repository.importText(fileName: 'scanned.pdf', bytes: [1, 2, 3]),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        repository.importText(fileName: 'empty.txt', bytes: []),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        repository.importText(fileName: 'bad.txt', bytes: [0xff, 0xfe]),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        repository.importText(
          fileName: 'unsafe.txt',
          bytes: utf8.encode('A valid document.'),
          sourceUrl: 'http://example.org/reference',
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        repository.importText(
          fileName: 'bad-date.txt',
          bytes: utf8.encode('A valid document.'),
          publicationDate: '2025-02-31',
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('retrieves and ranks local excerpts with provenance', () async {
    await _import(
      repository,
      fileName: 'unrelated.md',
      text: '# Astronomy\nStars and galaxies are studied in astronomy.',
      sourceName: 'Astronomy notes',
    );
    await _import(
      repository,
      fileName: 'acetaminophen.md',
      text: '''
# Acetaminophen
Acetaminophen is used to relieve pain and reduce fever. Follow the product label.
''',
      sourceName: 'User-provided medicine reference',
      sourceUrl: 'https://example.org/medicine',
      license: 'Unknown',
    );

    final result = await repository.retrieve('What is acetaminophen used for?');

    expect(result.performed, isTrue);
    expect(result.sources, hasLength(1));
    expect(result.sources.single.citationId, '1');
    expect(result.sources.single.title, 'acetaminophen');
    expect(
      result.sources.single.sourceName,
      'User-provided medicine reference',
    );
    expect(result.sources.single.content, contains('reduce fever'));
    expect(result.promptContext, contains('https://example.org/medicine'));
  });

  test(
    'returns an explicit empty local result below lexical relevance',
    () async {
      await _import(
        repository,
        fileName: 'acetaminophen.txt',
        text: 'Acetaminophen is used to relieve pain and reduce fever.',
      );

      final medical = await repository.retrieve(
        'What are the side effects of astronomy?',
      );
      final nonMedical = await repository.retrieve('Tell me a fun fact.');

      expect(medical.performed, isTrue);
      expect(medical.sources, isEmpty);
      expect(nonMedical.performed, isFalse);
      expect(nonMedical.sources, isEmpty);
    },
  );

  test(
    're-indexes and removes document with cascading chunk deletion',
    () async {
      final imported = await _import(
        repository,
        fileName: 'long.txt',
        text: List.filled(
          45,
          'Medicine instructions should be followed as written on the product label.',
        ).join(' '),
      );
      final db = await database.database;
      final initialChunks = await db.query(
        'knowledge_chunks',
        where: 'document_id = ?',
        whereArgs: [imported.documentId],
      );
      expect(initialChunks.length, greaterThan(1));

      await repository.reindexDocument(imported.documentId);
      final rebuiltChunks = await db.query(
        'knowledge_chunks',
        where: 'document_id = ?',
        whereArgs: [imported.documentId],
      );
      expect(rebuiltChunks.length, initialChunks.length);
      expect(
        rebuiltChunks.map((row) => row['chunk_index']),
        List.generate(rebuiltChunks.length, (index) => index),
      );

      await repository.removeDocument(imported.documentId);
      expect(await repository.documents(), isEmpty);
      expect(await db.query('knowledge_chunks'), isEmpty);
    },
  );
}

Future<KnowledgeImportResult> _import(
  KnowledgeRepository repository, {
  required String fileName,
  required String text,
  String? sourceName,
  String? sourceUrl,
  String? jurisdiction,
  String? publicationDate,
  String? license,
}) => repository.importText(
  fileName: fileName,
  bytes: utf8.encode(text),
  sourceName: sourceName,
  sourceUrl: sourceUrl,
  jurisdiction: jurisdiction,
  publicationDate: publicationDate,
  license: license,
);
