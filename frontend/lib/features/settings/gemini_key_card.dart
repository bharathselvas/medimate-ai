import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/gemini_key.dart';

class GeminiKeyCard extends ConsumerStatefulWidget {
  const GeminiKeyCard({super.key});

  @override
  ConsumerState<GeminiKeyCard> createState() => _GeminiKeyCardState();
}

class _GeminiKeyCardState extends ConsumerState<GeminiKeyCard> {
  final _controller = TextEditingController();
  bool _checking = false;
  String? _result;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              hasKey ? 'A Gemini key is set.' : 'No Gemini key yet.',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Needed only for prescription scanning and the assistant. '
              'Get a free key at:',
            ),
            const SelectableText('aistudio.google.com/apikey'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('gemini-key-field'),
              controller: _controller,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Gemini API key'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('gemini-key-paste'),
              onPressed: _checking ? null : _paste,
              icon: const Icon(Icons.content_paste),
              label: const Text('Paste'),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('gemini-key-save'),
              onPressed: _checking ? null : _save,
              child: Text(_checking ? 'Checking…' : 'Save key'),
            ),
            if (_result != null) ...[
              const SizedBox(height: 8),
              Text(_result!, style: theme.textTheme.titleMedium),
            ],
            if (hasKey)
              TextButton(
                key: const Key('gemini-key-remove'),
                onPressed: _checking ? null : _remove,
                child: const Text('Remove key'),
              ),
            const SizedBox(height: 8),
            Text(
              'The key stays on this phone. What you scan or ask goes to '
              'Google; on the free tier Google may use it to improve its '
              'products.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    setState(() => _result = text.isEmpty ? 'Nothing to paste.' : null);
    if (text.isNotEmpty) _controller.text = text;
  }

  Future<void> _save() async {
    final key = _controller.text.trim();
    if (key.isEmpty) {
      setState(() => _result = 'Paste your key first.');
      return;
    }
    setState(() {
      _checking = true;
      _result = null;
    });
    final check = await ref.read(geminiKeyCheckProvider)(key);
    if (!mounted) return;
    if (check != GeminiKeyCheck.rejected) {
      await ref.read(geminiApiKeyProvider.notifier).save(key);
      if (!mounted) return;
      _controller.clear();
    }
    setState(() {
      _checking = false;
      _result = switch (check) {
        GeminiKeyCheck.works => 'Key works. Saved.',
        GeminiKeyCheck.rejected =>
          'Google rejected this key. It was not saved.',
        GeminiKeyCheck.unverified =>
          'Saved, but it could not be checked. Check your internet.',
      };
    });
  }

  Future<void> _remove() async {
    await ref.read(geminiApiKeyProvider.notifier).save('');
    if (mounted) setState(() => _result = 'Key removed.');
  }
}
