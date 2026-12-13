import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/prescription_image_picker.dart';
import '../data/prescription_image_preparer.dart';
import '../data/prescription_errors.dart';
import 'prescription_ocr_consent.dart';
import '../providers.dart';

class PrescriptionScanScreen extends ConsumerStatefulWidget {
  const PrescriptionScanScreen({super.key});

  @override
  ConsumerState<PrescriptionScanScreen> createState() =>
      _PrescriptionScanScreenState();
}

class _PrescriptionScanScreenState
    extends ConsumerState<PrescriptionScanScreen> {
  PrescriptionImageFile? _selectedFile;
  Uint8List? _imageBytes;
  int? _prescriptionId;
  bool _busy = false;
  String? _error;
  bool _needsKey = false;

  Future<void> _selectImage(PrescriptionImageSource source) async {
    setState(() {
      _error = null;
    });
    try {
      final file = await ref.read(prescriptionImagePickerProvider).pick(source);
      if (!mounted || file == null) return;
      final length = await file.length();
      if (length <= 0) {
        setState(() => _error = 'The selected image could not be read.');
        return;
      }
      if (length > maxPrescriptionImageBytes) {
        setState(() => _error = 'Choose an image no larger than 25 MB.');
        return;
      }
      final bytes = await file.readAsBytes();
      final format = _imageFormat(bytes);
      if (format == null) {
        setState(() => _error = 'Choose a valid JPEG, PNG, or WEBP image.');
        return;
      }
      setState(() {
        _selectedFile = file;
        _imageBytes = bytes;
        _prescriptionId = null;
        _error = null;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      final code = error.code.toLowerCase();
      final permissionDenied =
          code.contains('denied') || code.contains('permission');
      setState(() {
        _error = permissionDenied
            ? source == PrescriptionImageSource.camera
                  ? 'Camera access was denied. Allow camera access in Android settings, or choose an image from your gallery.'
                  : 'Photo access was denied. Allow photo access in Android settings, or try selecting the image again.'
            : 'The image could not be selected. Please try again.';
      });
    } on Exception {
      if (!mounted) return;
      setState(
        () => _error = 'The image could not be read. Please try another image.',
      );
    }
  }

  Future<void> _saveAndExtract() async {
    final file = _selectedFile;
    final bytes = _imageBytes;
    if (_busy || file == null || bytes == null) return;
    if (!await confirmPrescriptionImageSharing(context) || !mounted) return;
    final repository = ref.read(prescriptionRepositoryProvider);
    final ocrService = ref.read(prescriptionOcrServiceProvider);
    var prescriptionId = _prescriptionId;
    setState(() {
      _busy = true;
      _error = null;
      _needsKey = false;
    });

    try {
      if (prescriptionId == null) {
        final saved = await repository.save(bytes: bytes, filename: file.name);
        prescriptionId = saved.id;
        if (mounted) setState(() => _prescriptionId = prescriptionId);
      }
      await repository.beginExtraction(prescriptionId);
      final savedImage = await repository.readImage(prescriptionId);
      final extraction = await ocrService.extract(savedImage);
      final record = await repository.saveExtractionResult(
        prescriptionId,
        extraction,
      );
      if (!mounted) return;
      ref
        ..invalidate(prescriptionHistoryProvider)
        ..invalidate(prescriptionDetailsProvider(record.id));
      await context.push('/prescriptions/${record.id}/review');
    } on Exception catch (error) {
      if (prescriptionId != null) {
        await repository.markExtractionFailed(prescriptionId);
      }
      if (!mounted) return;
      setState(() {
        _prescriptionId = prescriptionId;
        _error = prescriptionErrorMessage(error);
        _needsKey = needsGeminiKey(error);
      });
      if (prescriptionId != null) {
        ref
          ..invalidate(prescriptionHistoryProvider)
          ..invalidate(prescriptionDetailsProvider(prescriptionId));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSavedPrescription() async {
    final id = _prescriptionId;
    if (id == null || _busy) return;
    await context.push('/prescriptions/$id/review');
  }

  void _clearSelection() {
    if (_busy) return;
    setState(() {
      _selectedFile = null;
      _imageBytes = null;
      _prescriptionId = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _imageBytes;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan prescription'),
        actions: [
          TextButton.icon(
            onPressed: () => context.push('/prescriptions'),
            icon: const Icon(Icons.history),
            label: const Text('History'),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'A clear photo helps with review',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Use a clear, well-lit photo of the full prescription. '
                        'The image is saved on this device and sent to Gemini '
                        'for OCR. Internet required; max 25 MB.',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'JPEG, PNG, or WEBP. The original image is preserved.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (bytes == null) ...[
                FilledButton.icon(
                  key: const Key('prescription-camera'),
                  onPressed: _busy
                      ? null
                      : () => _selectImage(PrescriptionImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Take photo'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('prescription-gallery'),
                  onPressed: _busy
                      ? null
                      : () => _selectImage(PrescriptionImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Choose image'),
                ),
              ] else ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    constraints: const BoxConstraints(maxHeight: 420),
                    alignment: Alignment.center,
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
                ),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.image_outlined),
                  title: Text(_selectedFile!.name),
                  subtitle: Text(_formatBytes(bytes.length)),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _clearSelection,
                  icon: const Icon(Icons.close),
                  label: const Text('Choose another image'),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  key: const Key('prescription-save'),
                  onPressed: _busy ? null : _saveAndExtract,
                  icon: const Icon(Icons.document_scanner_outlined),
                  label: Text(
                    _busy
                        ? 'Reading with Gemini…'
                        : _prescriptionId == null
                        ? 'Save and analyze'
                        : 'Retry OCR',
                  ),
                ),
                if (_prescriptionId != null)
                  TextButton(
                    onPressed: _busy ? null : _openSavedPrescription,
                    child: const Text('Open saved prescription'),
                  ),
              ],
              if (_busy) ...[
                const SizedBox(height: 18),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text('Saving image and reading prescription…'),
              ],
              if (_error != null) ...[
                const SizedBox(height: 16),
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(_error!),
                        if (_needsKey)
                          TextButton(
                            onPressed: () => context.push('/settings'),
                            child: const Text('Open Settings'),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'AI-extracted and unverified. Review every field before confirming.',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String? _imageFormat(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff) {
    return 'JPEG';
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
    return 'PNG';
  }
  if (bytes.length >= 12 &&
      String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
      String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
    return 'WEBP';
  }
  return null;
}

String _formatBytes(int bytes) => bytes >= 1024 * 1024
    ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
    : '${(bytes / 1024).ceil()} KB';
