import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as path;

import '../../../core/database/app_database.dart';

abstract interface class PrescriptionImageStorage {
  Future<String> save(Uint8List bytes);
  Future<String?> resolve(String relativePath);
  Future<void> delete(String relativePath);
}

class AppPrivatePrescriptionImageStorage implements PrescriptionImageStorage {
  AppPrivatePrescriptionImageStorage(
    this._database, {
    this.directory,
    Random? random,
  }) : _random = random ?? Random.secure();

  final Future<AppDatabase> _database;
  final Directory? directory;
  final Random _random;

  Future<Directory> get _root async {
    final configured = directory;
    if (configured != null) return configured;
    final database = await _database;
    final db = await database.database;
    return Directory(path.join(path.dirname(db.path), 'prescription_images'));
  }

  @override
  Future<String> save(Uint8List bytes) async {
    final extension = _extension(bytes);
    if (extension == null) {
      throw const FileSystemException(
        'Only JPEG, PNG, and WEBP prescription images are supported.',
      );
    }
    final root = await _root;
    await root.create(recursive: true);
    final filename =
        '${DateTime.now().toUtc().microsecondsSinceEpoch}-'
        '${_random.nextInt(1 << 32).toRadixString(16)}.$extension';
    final file = File(path.join(root.path, filename));
    await file.writeAsBytes(bytes, flush: true);
    return 'prescription_images/$filename';
  }

  @override
  Future<String?> resolve(String relativePath) async {
    if (!relativePath.startsWith('prescription_images/') ||
        path.isAbsolute(relativePath) ||
        path.normalize(relativePath) != relativePath) {
      return null;
    }
    final root = await _root;
    final file = File(path.join(root.path, path.basename(relativePath)));
    if (!await file.exists()) return null;
    return file.path;
  }

  @override
  Future<void> delete(String relativePath) async {
    final resolved = await resolve(relativePath);
    if (resolved == null) return;
    await File(resolved).delete();
  }

  static String? _extension(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff) {
      return 'jpg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0d &&
        bytes[5] == 0x0a &&
        bytes[6] == 0x1a &&
        bytes[7] == 0x0a) {
      return 'png';
    }
    if (bytes.length >= 12 &&
        String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
      return 'webp';
    }
    return null;
  }
}
