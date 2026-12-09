import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';

const _maxImportBytes = 2 * 1024 * 1024;
const _maxChunkCharacters = 1200;
const _chunkOverlapCharacters = 160;
const _maxRetrievedChunks = 5;
const _maxChunksPerDocument = 3;
const _maxPromptContextCharacters = 12000;

const _stopWords = {
  'a',
  'about',
  'an',
  'and',
  'are',
  'as',
  'at',
  'be',
  'by',
  'can',
  'do',
  'does',
  'for',
  'from',
  'how',
  'i',
  'in',
  'is',
  'it',
  'me',
  'my',
  'of',
  'on',
  'or',
  'the',
  'this',
  'to',
  'was',
  'what',
  'when',
  'which',
  'with',
  'would',
  'you',
};

const _medicalTerms = [
  r'\b(medicines?|medications?|meds|drugs?|pills?|tablets?|capsules?|'
      r'doses?|dosage|prescriptions?|side effects?|symptoms?|diseases?|'
      r'conditions?|treatments?|medical|health|allerg(?:y|ies)|pain|fever|'
      r'adverse effects?|warnings?|contraindications?|take|taking)\b',
  r'\b(?:what|which|how|tell me|does|do|is|are|can)\b.{0,100}\b'
      r'(?:used for|uses of|work|works|symptoms?|treat|treats|treatment|'
      r'side effects?|warning|warnings|safe|effective|cause|causes|'
      r'relieve|relieves|reduce|reduces)\b',
];

class KnowledgeDocument {
  const KnowledgeDocument({
    required this.id,
    required this.title,
    required this.sourceName,
    required this.fileName,
    required this.createdAt,
    required this.updatedAt,
    required this.chunkCount,
    this.sourceUrl,
    this.jurisdiction,
    this.publicationDate,
    this.license,
  });

  final int id;
  final String title;
  final String sourceName;
  final String fileName;
  final String? sourceUrl;
  final String? jurisdiction;
  final String? publicationDate;
  final String? license;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int chunkCount;

  factory KnowledgeDocument.fromRow(Map<String, Object?> row) =>
      KnowledgeDocument(
        id: row['id']! as int,
        title: row['title']! as String,
        sourceName: row['source_name']! as String,
        fileName: row['file_name']! as String,
        sourceUrl: row['source_url'] as String?,
        jurisdiction: row['jurisdiction'] as String?,
        publicationDate: row['publication_date'] as String?,
        license: row['license'] as String?,
        createdAt: DateTime.parse(row['created_at']! as String).toUtc(),
        updatedAt: DateTime.parse(row['updated_at']! as String).toUtc(),
        chunkCount: row['chunk_count']! as int,
      );
}

class KnowledgeImportResult {
  const KnowledgeImportResult({
    required this.documentId,
    required this.created,
  });

  final int documentId;
  final bool created;
}

class KnowledgeSource {
  const KnowledgeSource({
    required this.citationId,
    required this.documentId,
    required this.chunkId,
    required this.title,
    required this.sourceName,
    required this.content,
    required this.relevance,
    this.sourceUrl,
    this.jurisdiction,
    this.publicationDate,
    this.license,
    this.heading,
  });

  final String citationId;
  final int documentId;
  final int chunkId;
  final String title;
  final String sourceName;
  final String? sourceUrl;
  final String? jurisdiction;
  final String? publicationDate;
  final String? license;
  final String? heading;
  final String content;
  final double relevance;

  Map<String, Object?> toJson() => {
    'citation_id': citationId,
    'document_id': documentId,
    'chunk_id': chunkId,
    'title': title,
    'source_name': sourceName,
    'source_url': sourceUrl,
    'jurisdiction': jurisdiction,
    'publication_date': publicationDate,
    'license': license,
    'heading': heading,
    'relevance': relevance,
    'content': content,
  };

  factory KnowledgeSource.fromJson(Map<String, Object?> json) =>
      KnowledgeSource(
        citationId: json['citation_id']! as String,
        documentId: json['document_id']! as int,
        chunkId: json['chunk_id']! as int,
        title: json['title']! as String,
        sourceName: json['source_name']! as String,
        sourceUrl: json['source_url'] as String?,
        jurisdiction: json['jurisdiction'] as String?,
        publicationDate: json['publication_date'] as String?,
        license: json['license'] as String?,
        heading: json['heading'] as String?,
        content: json['content'] as String? ?? '',
        relevance: (json['relevance']! as num).toDouble(),
      );
}

class KnowledgeRetrievalResult {
  const KnowledgeRetrievalResult({
    required this.performed,
    required this.sources,
  });

  final bool performed;
  final List<KnowledgeSource> sources;

  String get promptContext => sources
      .map(
        (source) =>
            '[${source.citationId}] ${source.title}\n'
            'Source: ${source.sourceName}\n'
            'URL: ${source.sourceUrl ?? 'not provided'}\n'
            'Jurisdiction: ${source.jurisdiction ?? 'not recorded'}\n'
            'Publication date: ${source.publicationDate ?? 'not recorded'}\n'
            'License: ${source.license ?? 'not provided'}\n'
            'Section: ${source.heading ?? 'not recorded'}\n'
            'Excerpt:\n${source.content}',
      )
      .join('\n\n');
}

class KnowledgeRepository {
  const KnowledgeRepository(this._database);

  final Future<AppDatabase> _database;

  Future<List<KnowledgeDocument>> documents() async {
    final database = await _database;
    final rows = await (await database.database).rawQuery('''
      SELECT d.*, COUNT(c.id) AS chunk_count
      FROM knowledge_documents d
      LEFT JOIN knowledge_chunks c ON c.document_id = d.id
      GROUP BY d.id
      ORDER BY d.updated_at DESC, d.id DESC
    ''');
    return rows.map(KnowledgeDocument.fromRow).toList();
  }

  Future<KnowledgeImportResult> importText({
    required String fileName,
    required List<int> bytes,
    String? sourceName,
    String? sourceUrl,
    String? jurisdiction,
    String? publicationDate,
    String? license,
  }) async {
    final extension = path.extension(fileName).toLowerCase();
    if (extension != '.txt' && extension != '.md' && extension != '.markdown') {
      throw const FormatException(
        'Choose a UTF-8 plain-text (.txt) or Markdown (.md) document.',
      );
    }
    if (bytes.isEmpty || bytes.length > _maxImportBytes) {
      throw const FormatException(
        'The document must be between 1 byte and 2 MB.',
      );
    }
    late final String decoded;
    try {
      decoded = utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      throw const FormatException('The document must use UTF-8 text encoding.');
    }
    final normalizedText = _normalizeText(decoded);
    if (normalizedText.isEmpty || normalizedText.contains('\u0000')) {
      throw const FormatException(
        'The selected document contains no readable text.',
      );
    }
    final title = _cleanMetadata(
      path.basenameWithoutExtension(fileName),
      maxLength: 200,
    );
    if (title.isEmpty) {
      throw const FormatException('The document needs a valid filename.');
    }
    final sourceInput = sourceName?.trim();
    final normalizedSource = _cleanMetadata(
      sourceInput == null || sourceInput.isEmpty
          ? 'User-imported document (unverified)'
          : sourceInput,
      maxLength: 200,
    );
    final normalizedUrl = _normalizeUrl(sourceUrl);
    final normalizedJurisdiction = _cleanMetadata(
      jurisdiction ?? '',
      maxLength: 100,
    );
    final normalizedPublicationDate = _normalizePublicationDate(
      publicationDate,
    );
    final normalizedLicense = _cleanMetadata(license ?? '', maxLength: 500);
    final chunks = _chunkText(normalizedText);
    if (chunks.isEmpty) {
      throw const FormatException('The document contains no searchable text.');
    }

    final appDatabase = await _database;
    final contentHash = sha256.convert(utf8.encode(normalizedText)).toString();
    final now = _timestamp();
    return appDatabase.transaction((transaction) async {
      final existing = await transaction.query(
        'knowledge_documents',
        columns: ['id'],
        where: 'content_hash = ?',
        whereArgs: [contentHash],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        return KnowledgeImportResult(
          documentId: existing.single['id']! as int,
          created: false,
        );
      }
      final documentId = await transaction.insert('knowledge_documents', {
        'title': title,
        'source_name': normalizedSource,
        'source_url': normalizedUrl,
        'jurisdiction': normalizedJurisdiction.isEmpty
            ? null
            : normalizedJurisdiction,
        'publication_date': normalizedPublicationDate,
        'license': normalizedLicense.isEmpty ? null : normalizedLicense,
        'file_name': path.basename(fileName),
        'content_text': normalizedText,
        'content_hash': contentHash,
        'created_at': now,
        'updated_at': now,
      });
      await _insertChunks(transaction, documentId, chunks, now);
      return KnowledgeImportResult(documentId: documentId, created: true);
    });
  }

  Future<void> reindexDocument(int documentId) async {
    final database = await _database;
    await database.transaction((transaction) async {
      final rows = await transaction.query(
        'knowledge_documents',
        columns: ['content_text'],
        where: 'id = ?',
        whereArgs: [documentId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('The selected document is no longer available.');
      }
      final chunks = _chunkText(rows.single['content_text']! as String);
      await transaction.delete(
        'knowledge_chunks',
        where: 'document_id = ?',
        whereArgs: [documentId],
      );
      await _insertChunks(transaction, documentId, chunks, _timestamp());
      await transaction.update(
        'knowledge_documents',
        {'updated_at': _timestamp()},
        where: 'id = ?',
        whereArgs: [documentId],
      );
    });
  }

  Future<void> removeDocument(int documentId) async {
    final database = await _database;
    final deleted = await (await database.database).delete(
      'knowledge_documents',
      where: 'id = ?',
      whereArgs: [documentId],
    );
    if (deleted == 0) {
      throw StateError('The selected document is no longer available.');
    }
  }

  Future<KnowledgeRetrievalResult> retrieve(String query) async {
    final performed = shouldRetrieveMedicalKnowledge(query);
    if (!performed) {
      return const KnowledgeRetrievalResult(performed: false, sources: []);
    }
    final queryTerms = _terms(query).toSet();
    if (queryTerms.isEmpty) {
      return const KnowledgeRetrievalResult(performed: true, sources: []);
    }

    final database = await _database;
    final rows = await (await database.database).rawQuery('''
      SELECT c.id AS chunk_id, c.document_id, c.heading, c.content,
             d.title, d.source_name, d.source_url, d.jurisdiction,
             d.publication_date, d.license
      FROM knowledge_chunks c
      JOIN knowledge_documents d ON d.id = c.document_id
      ORDER BY c.document_id, c.chunk_index
    ''');
    if (rows.isEmpty) {
      return const KnowledgeRetrievalResult(performed: true, sources: []);
    }

    final chunkTerms = rows
        .map((row) => _terms(row['content']! as String))
        .toList();
    final documentFrequency = <String, int>{};
    for (final tokens in chunkTerms) {
      for (final term in tokens.toSet().intersection(queryTerms)) {
        documentFrequency.update(term, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final averageLength =
        chunkTerms.fold<int>(0, (sum, tokens) => sum + tokens.length) /
        chunkTerms.length;
    final totalWeight = queryTerms.fold<double>(0, (sum, term) {
      final frequency = documentFrequency[term] ?? 0;
      return sum +
          math.log(1 + (rows.length - frequency + 0.5) / (frequency + 0.5));
    });
    final ranked =
        <({Map<String, Object?> row, double score, double coverage})>[];
    for (var index = 0; index < rows.length; index++) {
      final tokens = chunkTerms[index];
      final frequencies = <String, int>{};
      for (final term in tokens) {
        if (queryTerms.contains(term)) {
          frequencies.update(term, (count) => count + 1, ifAbsent: () => 1);
        }
      }
      if (frequencies.isEmpty) continue;
      var score = 0.0;
      var matchedWeight = 0.0;
      for (final term in queryTerms) {
        final documentFrequencyForTerm = documentFrequency[term] ?? 0;
        final inverseDocumentFrequency = math.log(
          1 +
              (rows.length - documentFrequencyForTerm + 0.5) /
                  (documentFrequencyForTerm + 0.5),
        );
        final termFrequency = frequencies[term] ?? 0;
        if (termFrequency > 0) matchedWeight += inverseDocumentFrequency;
        final denominator =
            termFrequency + 1.2 * (0.25 + 0.75 * tokens.length / averageLength);
        score +=
            inverseDocumentFrequency *
            (termFrequency * 2.2) /
            (denominator == 0 ? 1 : denominator);
      }
      final coverage = totalWeight == 0 ? 0.0 : matchedWeight / totalWeight;
      if (coverage >= 0.35) {
        ranked.add((row: rows[index], score: score, coverage: coverage));
      }
    }
    ranked.sort((left, right) => right.score.compareTo(left.score));

    final sources = <KnowledgeSource>[];
    final chunksPerDocument = <int, int>{};
    final seenContent = <String>{};
    var contextLength = 0;
    for (final item in ranked) {
      final row = item.row;
      final documentId = row['document_id']! as int;
      if ((chunksPerDocument[documentId] ?? 0) >= _maxChunksPerDocument) {
        continue;
      }
      final content = (row['content']! as String).trim();
      if (!seenContent.add(content.toLowerCase())) continue;
      final source = KnowledgeSource(
        citationId: '${sources.length + 1}',
        documentId: documentId,
        chunkId: row['chunk_id']! as int,
        title: row['title']! as String,
        sourceName: row['source_name']! as String,
        sourceUrl: row['source_url'] as String?,
        jurisdiction: row['jurisdiction'] as String?,
        publicationDate: row['publication_date'] as String?,
        license: row['license'] as String?,
        heading: row['heading'] as String?,
        content: content,
        relevance: item.coverage,
      );
      final addedLength = _sourceContext(source).length + 2;
      if (contextLength + addedLength > _maxPromptContextCharacters) continue;
      sources.add(source);
      contextLength += addedLength;
      chunksPerDocument.update(
        documentId,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      if (sources.length >= _maxRetrievedChunks) break;
    }
    return KnowledgeRetrievalResult(performed: true, sources: sources);
  }

  static bool shouldRetrieveMedicalKnowledge(String query) => _medicalTerms.any(
    (pattern) => RegExp(pattern, caseSensitive: false).hasMatch(query),
  );

  static String _sourceContext(KnowledgeSource source) =>
      '[${source.citationId}] ${source.title}\n'
      'Source: ${source.sourceName}\n'
      'URL: ${source.sourceUrl ?? 'not provided'}\n'
      'Jurisdiction: ${source.jurisdiction ?? 'not recorded'}\n'
      'Publication date: ${source.publicationDate ?? 'not recorded'}\n'
      'License: ${source.license ?? 'not provided'}\n'
      'Section: ${source.heading ?? 'not recorded'}\n'
      'Excerpt:\n${source.content}';

  static List<String> _terms(String text) =>
      RegExp(r'[a-z0-9]+')
          .allMatches(text.toLowerCase())
          .map((match) => match[0]!)
          .where((term) => term.length > 1 && !_stopWords.contains(term))
          .toList();

  static String _normalizeText(String value) => value
      .replaceFirst('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
      .join('\n')
      .trim();

  static String _cleanMetadata(String value, {required int maxLength}) {
    final normalized = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    return normalized.substring(0, math.min(normalized.length, maxLength));
  }

  static String? _normalizeUrl(String? value) {
    final normalized = value?.trim() ?? '';
    if (normalized.isEmpty) return null;
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException(
        'Source links must be valid HTTPS URLs without embedded credentials.',
      );
    }
    return uri.toString();
  }

  static String? _normalizePublicationDate(String? value) {
    final normalized = value?.trim() ?? '';
    if (normalized.isEmpty) return null;
    final parsed = DateTime.tryParse(normalized);
    if (parsed == null ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(normalized) ||
        parsed.toIso8601String().substring(0, 10) != normalized) {
      throw const FormatException('Publication date must use YYYY-MM-DD.');
    }
    return normalized;
  }

  static List<({String? heading, String content})> _chunkText(String text) {
    final sections = <({String? heading, String text})>[];
    String? heading;
    final body = <String>[];
    void flush() {
      final sectionText = body.join('\n').trim();
      if (sectionText.isNotEmpty) {
        sections.add((heading: heading, text: sectionText));
      }
      body.clear();
    }

    for (final line in text.split('\n')) {
      final match = RegExp(r'^#{1,6}\s+(.+)$').firstMatch(line.trim());
      if (match != null) {
        flush();
        heading = match[1]!.trim();
      } else if (line.trim().isNotEmpty) {
        body.add(line.trim());
      } else if (body.isNotEmpty) {
        body.add('');
      }
    }
    flush();
    if (sections.isEmpty && text.trim().isNotEmpty) {
      sections.add((heading: null, text: text.trim()));
    }

    final chunks = <({String? heading, String content})>[];
    for (final section in sections) {
      var remaining = section.text;
      while (remaining.isNotEmpty) {
        final end = math.min(remaining.length, _maxChunkCharacters);
        var cut = end;
        if (end < remaining.length) {
          final boundary = remaining.lastIndexOf(' ', end);
          if (boundary > end * 0.6) cut = boundary;
        }
        final part = remaining.substring(0, cut).trim();
        if (part.isNotEmpty) {
          chunks.add((heading: section.heading, content: part));
        }
        if (cut >= remaining.length) break;
        final next = math.max(0, cut - _chunkOverlapCharacters);
        final nextBoundary = remaining.indexOf(' ', next);
        remaining = remaining.substring(
          nextBoundary < 0 ? next : nextBoundary + 1,
        );
      }
    }
    return chunks;
  }

  static Future<void> _insertChunks(
    Transaction transaction,
    int documentId,
    List<({String? heading, String content})> chunks,
    String now,
  ) async {
    for (var index = 0; index < chunks.length; index++) {
      final chunk = chunks[index];
      await transaction.insert('knowledge_chunks', {
        'document_id': documentId,
        'chunk_index': index,
        'heading': chunk.heading,
        'content': chunk.content,
        'created_at': now,
      });
    }
  }

  static String _timestamp() => DateTime.now().toUtc().toIso8601String();
}
