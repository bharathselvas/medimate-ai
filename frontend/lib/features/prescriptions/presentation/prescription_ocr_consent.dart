import 'package:material_ui/material_ui.dart';

Future<bool> confirmPrescriptionImageSharing(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send prescription image to Gemini?'),
        content: const Text(
          'The prescription image may contain your name and health information. '
          'It will be sent to Google Gemini for transcription. The image is '
          'also stored locally on this device. If you decline, it stays local '
          'and you can enter the details manually.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it on this device'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send image to Gemini'),
          ),
        ],
      ),
    ) ??
    false;
