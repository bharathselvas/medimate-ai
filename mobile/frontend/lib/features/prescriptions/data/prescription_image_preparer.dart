import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

const maxPrescriptionImageBytes = 25 * 1024 * 1024;
const maxGeminiImageBytes = 10 * 1024 * 1024;
const _maxImagePixels = 40 * 1000 * 1000;
const _maxImageDimension = 5000;
const _minimumImageDimension = 2500;

class PreparedPrescriptionImage {
  const PreparedPrescriptionImage({
    required this.bytes,
    required this.mimeType,
  });

  final Uint8List bytes;
  final String mimeType;
}

class PrescriptionImagePreparer {
  const PrescriptionImagePreparer();

  Future<PreparedPrescriptionImage> prepare(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxPrescriptionImageBytes) {
      _invalidImage();
    }
    final mimeType = detectMimeType(bytes);
    if (mimeType == null) _invalidImage();
    final result = await Isolate.run(() {
      try {
        return (image: _prepareImage(bytes, mimeType), error: null as String?);
      } on Exception catch (error) {
        return (image: null as PreparedPrescriptionImage?, error: '$error');
      }
    });
    final image = result.image;
    if (image == null) {
      throw PrescriptionImagePreparationException(
        result.error ?? 'The prescription image could not be decoded. Choose a valid image.',
      );
    }
    return image;
  }

  static String? detectMimeType(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff) {
      return 'image/jpeg';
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
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    return null;
  }
}

PreparedPrescriptionImage _prepareImage(Uint8List bytes, String mimeType) {
  final decoded = switch (mimeType) {
    'image/jpeg' => img.decodeJpg(bytes, maxPixels: _maxImagePixels),
    'image/png' => img.PngDecoder(
      maxPixels: _maxImagePixels,
    ).decode(bytes, frame: 0),
    'image/webp' => _decodeWebP(bytes),
    _ => null,
  };
  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    _invalidImage();
  }

  final orientation = decoded.exif.imageIfd.orientation;
  final hasOrientation = orientation != null && orientation != 1;
  final oriented = img.bakeOrientation(decoded);
  final needsResize =
      oriented.width > _maxImageDimension ||
      oriented.height > _maxImageDimension;
  if (!hasOrientation && !needsResize && bytes.length <= maxGeminiImageBytes) {
    return PreparedPrescriptionImage(bytes: bytes, mimeType: mimeType);
  }

  var candidate = oriented;
  if (needsResize) {
    final scale =
        _maxImageDimension /
        (oriented.width > oriented.height ? oriented.width : oriented.height);
    candidate = img.copyResize(
      oriented,
      width: (oriented.width * scale).round(),
      height: (oriented.height * scale).round(),
      interpolation: img.Interpolation.average,
    );
  }

  for (var pass = 0; pass < 6; pass++) {
    for (final quality in const [95, 90, 85, 80, 75]) {
      final encoded = img.encodeJpg(candidate, quality: quality);
      if (encoded.length <= maxGeminiImageBytes) {
        return PreparedPrescriptionImage(
          bytes: encoded,
          mimeType: 'image/jpeg',
        );
      }
    }
    final longest = candidate.width > candidate.height
        ? candidate.width
        : candidate.height;
    if (longest <= _minimumImageDimension) break;
    final scale = (_minimumImageDimension / longest).clamp(0.7, 0.9);
    candidate = img.copyResize(
      candidate,
      width: (candidate.width * scale).round(),
      height: (candidate.height * scale).round(),
      interpolation: img.Interpolation.average,
    );
  }
  throw const PrescriptionImagePreparationException(
    'The prescription image could not be compressed enough to send securely.',
  );
}

img.Image? _decodeWebP(Uint8List bytes) {
  final decoder = img.WebPDecoder(bytes)..maxPixels = _maxImagePixels;
  return decoder.decode(bytes, frame: 0);
}

Never _invalidImage() => throw const PrescriptionImagePreparationException(
  'The saved image is corrupted or unsupported. Choose a valid JPEG, PNG, or WEBP image.',
);

class PrescriptionImagePreparationException implements Exception {
  const PrescriptionImagePreparationException(this.message);

  final String message;

  @override
  String toString() => message;
}
