import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import 'medication.dart';
import 'medication_management_models.dart';
import 'medication_repository.dart';

const rxNormApiBaseUrl = 'https://rxnav.nlm.nih.gov/REST/';
const _rxNormCacheDuration = Duration(hours: 12);
const _supportedTermTypes = {'IN', 'SBD', 'SCD'};
final _strengthPattern = RegExp(
  r'\d+(?:\.\d+)?\s*(?:mcg|ug|mg|g|kg|ml|l|meq|mmol|units?|%)',
  caseSensitive: false,
);

class MedicationRelatedRepository {
  const MedicationRelatedRepository(this._database, this._dio);

  final Future<AppDatabase> _database;
  final Dio _dio;

  Future<MedicationIdentityResult> lookupIdentity({
    required String name,
    String? strength,
    String? dosageForm,
    String? route,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      return MedicationIdentityResult(
        originalMedicineName: name,
        status: 'unresolved',
        message: 'A medicine name is required for identity lookup.',
        candidates: const [],
        reasonCode: 'empty_medication_name',
      );
    }

    final cacheKey = jsonEncode([
      normalizedName,
      strength?.trim(),
      dosageForm?.trim(),
      route?.trim(),
    ]);
    final cached = await _cachedResult(cacheKey);
    if (cached != null) return cached;

    MedicationIdentityResult result;
    try {
      final response = await _getJson('drugs.json', {'name': normalizedName});
      final version = await _providerVersion();
      final candidates = _extractCandidates(response, version);
      var products = candidates
          .where(
            (candidate) =>
                {'SBD', 'SCD'}.contains(candidate.termType) &&
                _nameMatches(normalizedName, candidate),
          )
          .where(
            (candidate) => _qualifiersMatch(
              candidate,
              strength: strength,
              dosageForm: dosageForm,
              route: route,
            ),
          )
          .toList();

      if (products.length == 1) {
        final product = await _enrichProduct(products.single, version);
        result = product.ingredients.isEmpty
            ? MedicationIdentityResult(
                originalMedicineName: normalizedName,
                status: 'unresolved',
                message: 'RxNorm did not return an ingredient mapping for this product.',
                candidates: [product],
                providerVersion: version,
                reasonCode: 'provider_ingredient_mapping_missing',
              )
            : MedicationIdentityResult(
                originalMedicineName: normalizedName,
                status: 'resolved',
                identity: product,
                candidates: [product],
                providerVersion: version,
                message:
                    'A unique RxNorm product identity matched the supplied '
                    'name and available details. This is terminology matching, '
                    'not an interaction or safety assessment.',
              );
      } else if (products.isEmpty &&
          strength?.trim().isNotEmpty != true &&
          dosageForm?.trim().isNotEmpty != true &&
          route?.trim().isNotEmpty != true) {
        final exactIngredients = {
          for (final candidate in candidates)
            if (candidate.termType == 'IN' &&
                _normalizedText(normalizedName) ==
                    _normalizedText(candidate.canonicalName))
              candidate.providerIdentifier: candidate,
        };
        if (exactIngredients.length == 1) {
          final ingredient = exactIngredients.values.single;
          final enriched = ingredient.copyWith(
            ingredients: [
              MedicationIngredientIdentity(
                providerIdentifier: ingredient.providerIdentifier,
                canonicalName: ingredient.canonicalName,
                termType: 'IN',
              ),
            ],
          );
          result = MedicationIdentityResult(
            originalMedicineName: normalizedName,
            status: 'resolved',
            identity: enriched,
            candidates: [enriched],
            providerVersion: version,
            message:
                'The exact RxNorm ingredient term was normalized. The source '
                'medicine product, strength, and dosage form may still be unknown.',
          );
        } else {
          result = _unmatchedResult(normalizedName, candidates, version);
        }
      } else {
        result = _unmatchedResult(normalizedName, products, version);
      }
    } on DioException {
      result = _unavailableResult(normalizedName);
    } on FormatException {
      result = _unavailableResult(normalizedName);
    }
    if (result.status != 'unavailable') {
      await _cacheResult(cacheKey, result);
    }
    return result;
  }

  Future<MedicationIdentityResult> resolveIdentity(int medicationId) async {
    final medication = await MedicationRepository(_database).get(medicationId);
    final result = await lookupIdentity(
      name: medication.name,
      strength: medication.strength,
      dosageForm: medication.dosageForm,
      route: medication.route,
    );
    await saveResolution(medication, result);
    return result;
  }

  /// Saves a candidate the user picked from an ambiguous RxNorm lookup.
  ///
  /// The product's ingredients are fetched from RxNorm so the safety checks
  /// can compare it with other medicines and allergies.
  Future<MedicationIdentityResult> selectCandidate(
    int medicationId,
    MedicationIdentity candidate,
  ) async {
    final medication = await MedicationRepository(_database).get(medicationId);
    final version = candidate.providerVersion ?? await _providerVersion();
    MedicationIdentity identity;
    try {
      identity = candidate.termType == 'IN'
          ? candidate.copyWith(
              providerVersion: version,
              ingredients: [
                MedicationIngredientIdentity(
                  providerIdentifier: candidate.providerIdentifier,
                  canonicalName: candidate.canonicalName,
                  termType: 'IN',
                ),
              ],
            )
          : await _enrichProduct(candidate, version);
    } on DioException {
      return _unavailableResult(medication.name);
    } on FormatException {
      return _unavailableResult(medication.name);
    }
    final result = identity.ingredients.isEmpty
        ? MedicationIdentityResult(
            originalMedicineName: medication.name,
            status: 'unresolved',
            message:
                'RxNorm did not return the ingredients for this product. '
                'Try another match.',
            candidates: [identity],
            providerVersion: version,
            reasonCode: 'provider_ingredient_mapping_missing',
          )
        : MedicationIdentityResult(
            originalMedicineName: medication.name,
            status: 'resolved',
            identity: identity,
            candidates: [identity],
            providerVersion: version,
            message:
                'You chose this RxNorm match. This is terminology matching, '
                'not an interaction or safety assessment.',
          );
    if (result.status == 'resolved') await saveResolution(medication, result);
    return result;
  }

  Future<void> saveResolution(
    Medication medication,
    MedicationIdentityResult result,
  ) async {
    if (result.originalMedicineName != medication.name) {
      throw StateError(
        'Medicine details changed after the identity lookup. Review the identity again.',
      );
    }
    final appDatabase = await _database;
    final resolvedAt = DateTime.now().toUtc();
    final savedResult = MedicationIdentityResult(
      originalMedicineName: result.originalMedicineName,
      status: result.status,
      message: result.message,
      identity: result.identity,
      candidates: result.candidates,
      providerVersion: result.providerVersion,
      reasonCode: result.reasonCode,
      resolvedAt: resolvedAt,
    );
    await appDatabase.transaction((transaction) async {
      await transaction.insert('medication_identity_resolutions', {
        'medication_id': medication.id,
        'status': result.status,
        'original_medicine_name': medication.name,
        'original_strength': medication.strength,
        'original_dosage_form': medication.dosageForm,
        'original_route': medication.route,
        'result_json': jsonEncode(savedResult.toJson()),
        'resolved_at': resolvedAt.toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<MedicationIdentityResult> savedIdentity(int medicationId) async {
    final medication = await MedicationRepository(_database).get(medicationId);
    final database = await _database;
    final rows = await (await database.database).query(
      'medication_identity_resolutions',
      where: 'medication_id = ?',
      whereArgs: [medicationId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return MedicationIdentityResult.notAttempted(medication.name);
    }
    final row = rows.single;
    final savedName = row['original_medicine_name']! as String;
    final savedStrength = row['original_strength'] as String?;
    final savedForm = row['original_dosage_form'] as String?;
    final savedRoute = row['original_route'] as String?;
    if (savedName != medication.name ||
        savedStrength != medication.strength ||
        savedForm != medication.dosageForm ||
        savedRoute != medication.route) {
      return MedicationIdentityResult(
        originalMedicineName: medication.name,
        status: 'stale',
        message:
            'Medicine identity details changed after the last lookup. Review '
            'the identity again; the old match is not used for safety checks.',
        candidates: const [],
        reasonCode: 'identity_resolution_does_not_match_current_record',
        resolvedAt: DateTime.parse(row['resolved_at']! as String),
      );
    }
    final decoded = jsonDecode(row['result_json']! as String);
    if (decoded is! Map || decoded.keys.any((key) => key is! String)) {
      throw const FormatException(
        'Saved medicine identity data is unreadable.',
      );
    }
    return MedicationIdentityResult.fromJson(
      Map<String, dynamic>.from(decoded),
    );
  }

  Future<MedicationIdentityResult?> _cachedResult(String cacheKey) async {
    final database = await _database;
    final db = await database.database;
    final rows = await db.query(
      'rxnorm_lookup_cache',
      columns: ['response_json', 'expires_at'],
      where: 'cache_key = ?',
      whereArgs: [cacheKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (!DateTime.parse(row['expires_at']! as String)
        .isAfter(DateTime.now().toUtc())) {
      await db.delete(
        'rxnorm_lookup_cache',
        where: 'cache_key = ?',
        whereArgs: [cacheKey],
      );
      return null;
    }
    final decoded = jsonDecode(row['response_json']! as String);
    if (decoded is! Map || decoded.keys.any((key) => key is! String)) {
      throw const FormatException(
        'Cached medicine identity data is unreadable.',
      );
    }
    return MedicationIdentityResult.fromJson(
      Map<String, dynamic>.from(decoded),
    );
  }

  Future<void> _cacheResult(
    String cacheKey,
    MedicationIdentityResult result,
  ) async {
    final database = await _database;
    final now = DateTime.now().toUtc();
    await (await database.database).insert('rxnorm_lookup_cache', {
      'cache_key': cacheKey,
      'response_json': jsonEncode(result.toJson()),
      'expires_at': now.add(_rxNormCacheDuration).toIso8601String(),
      'updated_at': now.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, dynamic>> _getJson(
    String endpoint, [
    Map<String, String>? queryParameters,
  ]) async {
    final response = await _dio.get<Object?>(
      endpoint,
      queryParameters: queryParameters,
      options: Options(validateStatus: (_) => true),
    );
    if (response.statusCode != 200 ||
        response.data is! Map ||
        (response.data as Map).keys.any((key) => key is! String)) {
      throw const FormatException('RxNorm response was unavailable.');
    }
    return Map<String, dynamic>.from(response.data! as Map);
  }

  Future<String?> _providerVersion() async {
    try {
      final response = await _getJson('version.json');
      final value = response['version'];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    } on DioException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<List<MedicationIngredientIdentity>> _related(
    String rxcui,
    String termType,
  ) async {
    final response = await _getJson('rxcui/$rxcui/related.json', {
      'tty': termType,
    });
    final group = response['relatedGroup'];
    final conceptGroups = group is Map ? group['conceptGroup'] : null;
    if (conceptGroups is! List) return const [];
    final ingredients = <String, MedicationIngredientIdentity>{};
    for (final conceptGroup in conceptGroups.whereType<Map>()) {
      final properties = conceptGroup['conceptProperties'];
      if (properties is! List) continue;
      for (final item in properties.whereType<Map>()) {
        final identifier = item['rxcui'];
        final name = item['name'];
        if (identifier is! String ||
            !RegExp(r'^\d+$').hasMatch(identifier) ||
            name is! String ||
            name.trim().isEmpty) {
          continue;
        }
        ingredients[identifier] = MedicationIngredientIdentity(
          providerIdentifier: identifier,
          canonicalName: name.trim(),
          termType: termType,
        );
      }
    }
    return ingredients.values.toList();
  }

  Future<MedicationIdentity> _enrichProduct(
    MedicationIdentity product,
    String? version,
  ) async {
    final ingredients = await _related(product.providerIdentifier, 'IN');
    final forms = await _related(product.providerIdentifier, 'DF');
    final brands = await _related(product.providerIdentifier, 'BN');
    final dosageForm = forms.length == 1 ? forms.single.canonicalName : null;
    final brandName = brands.length == 1
        ? brands.single.canonicalName
        : _bracketedBrand(product.canonicalName);
    return product.copyWith(
      brandName: brandName,
      genericName: ingredients.isEmpty
          ? null
          : ingredients.map((item) => item.canonicalName).join(', '),
      dosageForm: dosageForm,
      route: product.route ?? _routeFromDosageForm(dosageForm),
      providerVersion: version,
      ingredients: ingredients,
    );
  }

  static MedicationIdentityResult _unmatchedResult(
    String name,
    List<MedicationIdentity> candidates,
    String? version,
  ) {
    if (candidates.isNotEmpty) {
      return MedicationIdentityResult(
        originalMedicineName: name,
        status: 'ambiguous',
        message:
            'RxNorm returned multiple or insufficiently specific matches. '
            'Review the exact name, strength, and dosage form; no match was selected.',
        candidates: candidates.take(20).toList(),
        providerVersion: version,
        reasonCode: 'identity_requires_more_specific_product_details',
      );
    }
    return MedicationIdentityResult(
      originalMedicineName: name,
      status: 'unresolved',
      message: 'No RxNorm identity matched the recorded medicine name.',
      candidates: const [],
      providerVersion: version,
      reasonCode: 'no_rxnorm_match',
    );
  }

  static MedicationIdentityResult _unavailableResult(String name) =>
      MedicationIdentityResult(
        originalMedicineName: name,
        status: 'unavailable',
        message:
            'The RxNorm terminology service is unavailable. Your local '
            'medicine record is unchanged; identity remains unverified.',
        candidates: const [],
        reasonCode: 'terminology_provider_unavailable',
      );

  static List<MedicationIdentity> _extractCandidates(
    Map<String, dynamic> response,
    String? version,
  ) {
    final drugGroup = response['drugGroup'];
    final conceptGroups = drugGroup is Map ? drugGroup['conceptGroup'] : null;
    if (conceptGroups is! List) return const [];
    final candidates = <String, MedicationIdentity>{};
    for (final group in conceptGroups.whereType<Map>()) {
      final properties = group['conceptProperties'];
      if (properties is! List) continue;
      for (final item in properties.whereType<Map>()) {
        final identifier = item['rxcui'];
        final termType = item['tty'];
        final name = item['name'];
        if (identifier is! String ||
            !RegExp(r'^\d+$').hasMatch(identifier) ||
            termType is! String ||
            !_supportedTermTypes.contains(termType) ||
            name is! String ||
            name.trim().isEmpty ||
            item['suppress'] == 'Y') {
          continue;
        }
        candidates.putIfAbsent(
          identifier,
          () => MedicationIdentity(
            providerKey: 'rxnorm',
            providerIdentifier: identifier,
            canonicalName: name.trim(),
            termType: termType,
            sourceUrl: '${rxNormApiBaseUrl}rxcui/$identifier/properties.json',
            providerVersion: version,
            strength: _extractStrength(name),
            ingredients: const [],
          ),
        );
      }
    }
    return candidates.values.toList();
  }

  static bool _nameMatches(String query, MedicationIdentity candidate) {
    final target = _normalizedText(query);
    if ({
      _normalizedText(candidate.canonicalName),
      _normalizedText(_withoutBracketedBrand(candidate.canonicalName)),
    }.contains(target)) {
      return true;
    }
    final brand = _bracketedBrand(candidate.canonicalName);
    if (brand != null && target == _normalizedText(brand)) return true;
    final generic = _genericPrefix(candidate.canonicalName);
    return generic != null && target == _normalizedText(generic);
  }

  static bool _qualifiersMatch(
    MedicationIdentity candidate, {
    String? strength,
    String? dosageForm,
    String? route,
  }) {
    if (strength?.trim().isNotEmpty == true) {
      final requested = _strengthTokens(strength!);
      final supplied = _strengthTokens(candidate.canonicalName);
      if (requested.isEmpty || requested.join('|') != supplied.join('|')) {
        return false;
      }
    }
    if (dosageForm?.trim().isNotEmpty == true &&
        !_containsTokenPhrase(candidate.canonicalName, dosageForm!)) {
      return false;
    }
    if (route?.trim().isNotEmpty == true) {
      return _containsTokenPhrase(candidate.canonicalName, route!);
    }
    return true;
  }

  static String _normalizedText(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static String _withoutBracketedBrand(String value) =>
      value.replaceFirst(RegExp(r'\s*\[[^\]]+\]\s*$'), '').trim();

  static String? _bracketedBrand(String value) =>
      RegExp(r'\[([^\]]+)\]\s*$').firstMatch(value)?.group(1)?.trim();

  static String? _genericPrefix(String value) {
    final match = _strengthPattern.firstMatch(value);
    return match == null ? null : value.substring(0, match.start).trim();
  }

  static List<String> _strengthTokens(String? value) => value == null
      ? const []
      : _strengthPattern
            .allMatches(value)
            .map(
              (match) => match[0]!.replaceAll(RegExp(r'\s+'), '').toLowerCase(),
            )
            .toList();

  static String? _extractStrength(String value) {
    final values = _strengthTokens(value);
    return values.isEmpty ? null : values.join(' / ');
  }

  static bool _containsTokenPhrase(String value, String phrase) {
    final tokens = RegExp(r'[a-z0-9]+')
        .allMatches(value.toLowerCase())
        .map((match) => match[0]!)
        .toList();
    final phraseTokens = RegExp(r'[a-z0-9]+')
        .allMatches(phrase.toLowerCase())
        .map((match) => match[0]!)
        .toList();
    if (phraseTokens.isEmpty || phraseTokens.length > tokens.length) {
      return false;
    }
    for (var index = 0; index <= tokens.length - phraseTokens.length; index++) {
      var matches = true;
      for (var offset = 0; offset < phraseTokens.length; offset++) {
        if (tokens[index + offset] != phraseTokens[offset]) {
          matches = false;
          break;
        }
      }
      if (matches) return true;
    }
    return false;
  }

  static String? _routeFromDosageForm(String? dosageForm) {
    if (dosageForm == null) return null;
    final normalized = dosageForm.toLowerCase();
    for (final route in ['oral', 'topical', 'inhalation', 'injection']) {
      if (normalized.contains(route)) return route;
    }
    return null;
  }
}

extension on MedicationIdentity {
  MedicationIdentity copyWith({
    String? brandName,
    String? genericName,
    String? dosageForm,
    String? route,
    String? providerVersion,
    List<MedicationIngredientIdentity>? ingredients,
  }) => MedicationIdentity(
    providerKey: providerKey,
    providerIdentifier: providerIdentifier,
    canonicalName: canonicalName,
    termType: termType,
    brandName: brandName ?? this.brandName,
    genericName: genericName ?? this.genericName,
    strength: strength,
    dosageForm: dosageForm ?? this.dosageForm,
    route: route ?? this.route,
    sourceUrl: sourceUrl,
    providerVersion: providerVersion ?? this.providerVersion,
    ingredients: ingredients ?? this.ingredients,
  );
}
