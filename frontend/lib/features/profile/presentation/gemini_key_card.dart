import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/gemini_key.dart';

class GeminiKeyCard extends ConsumerStatefulWidget {
  const GeminiKeyCard({super.key});

  @override
  ConsumerState<GeminiKeyCard> createState() => _GeminiKeyCardState();
}

class _GeminiKeyCardState extends ConsumerState<GeminiKeyCard> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              hasKey ? 'A Gemini key is set.' : 'No Gemini key yet.',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Needed only for prescription scanning and the assistant. What '
              'you send goes to Google; on the free tier Google may use it to '
              'improve its products.',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('gemini-key-field'),
              controller: _controller,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Gemini API key'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('gemini-key-save'),
              onPressed: _save,
              child: const Text('Save key'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    final removing = _controller.text.trim().isEmpty;
    await ref.read(geminiApiKeyProvider.notifier).save(_controller.text);
    if (!mounted) return;
    _controller.clear();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(removing ? 'Key removed' : 'Key saved')),
    );
  }
}
