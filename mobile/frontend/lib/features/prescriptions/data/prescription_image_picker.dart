import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

enum PrescriptionImageSource { camera, gallery }

class PrescriptionImageFile {
  const PrescriptionImageFile({required this.name, required this.file});

  final String name;
  final XFile file;

  Future<int> length() => file.length();

  Future<Uint8List> readAsBytes() => file.readAsBytes();
}

abstract interface class PrescriptionImagePicker {
  Future<PrescriptionImageFile?> pick(PrescriptionImageSource source);
}

class DevicePrescriptionImagePicker implements PrescriptionImagePicker {
  DevicePrescriptionImagePicker({ImagePicker? picker})
    : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<PrescriptionImageFile?> pick(PrescriptionImageSource source) async {
    final image = await _picker.pickImage(
      source: source == PrescriptionImageSource.camera
          ? ImageSource.camera
          : ImageSource.gallery,
      requestFullMetadata: false,
    );
    if (image == null) return null;
    return PrescriptionImageFile(name: image.name, file: image);
  }
}
