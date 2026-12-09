import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../data/knowledge_repository.dart';
import '../providers.dart';

class KnowledgeBaseScreen extends ConsumerStatefulWidget {
  const KnowledgeBaseScreen({super.key});

  @override
  ConsumerState<KnowledgeBaseScreen> createState() =>
      _KnowledgeBaseScreenState();
}

class _KnowledgeBaseScreenState extends ConsumerState<KnowledgeBaseScreen> {
  bool _importing = false;

  Future<void> _importDocument() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final selection = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['txt', 'md', 'markdown'],
        withData: true,
      );
      if (selection == null || selection.files.isEmpty || !mounted) return;
      final file = selection.files.single;
      final bytes =
          file.bytes ??
          (file.path == null ? null : await File(file.path!).readAsBytes());
      if (bytes == null) {
        throw const FormatException(
          'The selected file could not be read. Choose it again and retry.',
        );
      }
      final metadata = await _requestSourceMetadata();
      if (metadata == null || !mounted) return;
      final result = await ref
          .read(knowledgeRepositoryProvider)
          .importText(
            fileName: file.name,
            bytes: bytes,
            sourceName: metadata.sourceName,
            sourceUrl: metadata.sourceUrl,
            jurisdiction: metadata.jurisdiction,
            publicationDate: metadata.publicationDate,
            license: metadata.license,
          );
      ref.invalidate(knowledgeDocumentsProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.created
                ? 'Document indexed on this device.'
                : 'This document is already in your local library.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_importError(error))));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<_SourceMetadata?> _requestSourceMetadata() async {
    final publisherController = TextEditingController(
      text: 'User-imported document (unverified)',
    );
    final urlController = TextEditingController();
    final jurisdictionController = TextEditingController();
    final publicationDateController = TextEditingController();
    final licenseController = TextEditingController();
    try {
      return await showDialog<_SourceMetadata>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Document source details'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Only import documents you are allowed to use. '
                  'Details are stored locally and are not independently verified.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: publisherController,
                  maxLength: 200,
                  decoration: const InputDecoration(
                    labelText: 'Publisher/source name',
                  ),
                ),
                TextField(
                  controller: urlController,
                  maxLength: 2000,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'HTTPS source URL (optional)',
                  ),
                ),
                TextField(
                  controller: jurisdictionController,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Jurisdiction (optional)',
                  ),
                ),
                TextField(
                  controller: publicationDateController,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    labelText: 'Publication date YYYY-MM-DD (optional)',
                  ),
                ),
                TextField(
                  controller: licenseController,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: 'License (optional)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                _SourceMetadata(
                  sourceName: publisherController.text,
                  sourceUrl: urlController.text,
                  jurisdiction: jurisdictionController.text,
                  publicationDate: publicationDateController.text,
                  license: licenseController.text,
                ),
              ),
              child: const Text('Index locally'),
            ),
          ],
        ),
      );
    } finally {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        publisherController.dispose();
        urlController.dispose();
        jurisdictionController.dispose();
        publicationDateController.dispose();
        licenseController.dispose();
      });
    }
  }

  Future<void> _removeDocument(KnowledgeDocument document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this document?'),
        content: Text(
          '"${document.title}" and its local search index will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(knowledgeRepositoryProvider).removeDocument(document.id);
      ref.invalidate(knowledgeDocumentsProvider);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_importError(error))));
      }
    }
  }

  Future<void> _reindexDocument(KnowledgeDocument document) async {
    try {
      await ref.read(knowledgeRepositoryProvider).reindexDocument(document.id);
      ref.invalidate(knowledgeDocumentsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document search index rebuilt.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_importError(error))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final documents = ref.watch(knowledgeDocumentsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Local knowledge base')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importing ? null : _importDocument,
        icon: _importing
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.add),
        label: Text(_importing ? 'Indexing' : 'Import document'),
      ),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Documents remain on this device. Search uses local word matching; '
              'only relevant excerpts are sent to Gemini when you ask a '
              'supported online chat question. Imported content and source '
              'details are unverified. Scanned-PDF OCR is not supported.',
            ),
          ),
          Expanded(
            child: documents.when(
              loading: () =>
                  const LoadingView(label: 'Loading local documents'),
              error: (error, _) => ErrorView(
                message:
                    'Could not load local documents: ${_importError(error)}',
                onRetry: () => ref.invalidate(knowledgeDocumentsProvider),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return const EmptyState(
                    icon: Icons.menu_book_outlined,
                    title: 'No local documents',
                    message:
                        'Import a UTF-8 text or Markdown reference to enable '
                        'local retrieval. Retrieval is limited to the documents '
                        'you add.',
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 92),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final document = items[index];
                    return ExpansionTile(
                      key: Key('knowledge-document-${document.id}'),
                      leading: const Icon(Icons.description_outlined),
                      title: Text(document.title),
                      subtitle: Text(
                        '${document.chunkCount} local excerpts · '
                        '${document.fileName}',
                      ),
                      children: [
                        ListTile(
                          title: Text(document.sourceName),
                          subtitle: Text(
                            [
                              if (document.sourceUrl != null)
                                document.sourceUrl!,
                              if (document.jurisdiction != null)
                                'Jurisdiction: ${document.jurisdiction}',
                              if (document.publicationDate != null)
                                'Publication date: ${document.publicationDate}',
                              if (document.license != null)
                                'License: ${document.license}',
                              'Imported source details are not verified.',
                            ].join('\n'),
                          ),
                          isThreeLine: true,
                        ),
                        OverflowBar(
                          alignment: MainAxisAlignment.end,
                          children: [
                            TextButton.icon(
                              onPressed: () => _reindexDocument(document),
                              icon: const Icon(Icons.refresh),
                              label: const Text('Re-index'),
                            ),
                            TextButton.icon(
                              onPressed: () => _removeDocument(document),
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('Remove'),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceMetadata {
  const _SourceMetadata({
    required this.sourceName,
    required this.sourceUrl,
    required this.jurisdiction,
    required this.publicationDate,
    required this.license,
  });

  final String sourceName;
  final String sourceUrl;
  final String jurisdiction;
  final String publicationDate;
  final String license;
}

String _importError(Object error) {
  if (error is FormatException) return error.message;
  return 'The document operation failed. Please try again.';
}
