import 'dart:math';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../../knowledge/data/knowledge_repository.dart';
import '../../knowledge/presentation/knowledge_base_screen.dart';
import '../data/chat_errors.dart';
import '../data/chat_models.dart';
import '../data/personal_context.dart';
import '../providers.dart';

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  static const _suggestions = [
    'Explain my medicine directions',
    'Common side effects?',
    'What does this health term mean?',
    'Questions for my pharmacist?',
  ];

  final _messageController = TextEditingController();
  final _messageFocusNode = FocusNode();
  final _scrollController = ScrollController();
  int? _sessionId;
  String? _sessionTitle;
  String? _pendingRequestId;
  String? _pendingRequestContent;
  List<ChatMessage> _messages = [];
  bool _sending = false;
  bool _loadingHistory = false;
  bool _historyLoadFailed = false;
  bool _conversationUnavailable = false;
  bool _retryableMessage = false;
  String? _errorMessage;
  bool _needsKey = false;
  int _loadGeneration = 0;

  @override
  void dispose() {
    _messageController.dispose();
    _messageFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _openSession(ChatSessionSummary session) async {
    if (_sending) return;
    final generation = ++_loadGeneration;
    setState(() {
      _sessionId = session.id;
      _sessionTitle = session.title;
      _messages = [];
      _loadingHistory = true;
      _historyLoadFailed = false;
      _conversationUnavailable = false;
      _retryableMessage = false;
      _errorMessage = null;
    });
    try {
      final messages = await ref
          .read(chatRepositoryProvider)
          .messages(session.id);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _messages = messages;
        _loadingHistory = false;
      });
      _scrollToEnd();
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loadingHistory = false;
        _conversationUnavailable = _isNotFound(error);
        _historyLoadFailed = !_conversationUnavailable;
        if (_conversationUnavailable) {
          _sessionId = null;
          _sessionTitle = null;
        }
        _errorMessage = _errorText(error);
      });
    }
  }

  Future<void> _newConversation() async {
    if (_sending) return;
    final generation = ++_loadGeneration;
    setState(() {
      _sending = true;
      _loadingHistory = false;
      _historyLoadFailed = false;
      _conversationUnavailable = false;
      _errorMessage = null;
      _retryableMessage = false;
    });
    try {
      final session = await ref.read(chatRepositoryProvider).createSession();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _sessionId = session.id;
        _sessionTitle = session.title;
        _messages = [];
        _sending = false;
        _pendingRequestId = null;
        _pendingRequestContent = null;
      });
      ref.invalidate(chatSessionsProvider);
      _scrollToEnd();
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _sending = false;
        _errorMessage = _errorText(error);
      });
    }
  }

  Future<void> _send() async {
    final content = _messageController.text.trim();
    if (content.isEmpty || _sending || _loadingHistory) return;
    final shouldScroll = _isNearBottom;
    setState(() {
      _sending = true;
      _errorMessage = null;
      _retryableMessage = false;
      if (_pendingRequestContent != content) {
        _pendingRequestId = _newRequestId();
        _pendingRequestContent = content;
      }
    });
    try {
      final selection = PersonalContextSelection.forQuestion(content);
      final consentStore = ref.read(personalContextConsentStoreProvider);
      var sharingAllowed = await consentStore.isEnabled();
      if (!selection.isEmpty && !sharingAllowed) {
        sharingAllowed = await _requestPersonalContextConsent(selection);
        if (sharingAllowed) await consentStore.setEnabled(true);
      }
      final personalContext = selection.isEmpty
          ? null
          : await ref
                .read(personalContextServiceProvider)
                .prepare(selection, sharingAllowed: sharingAllowed);
      var sessionId = _sessionId;
      if (sessionId == null) {
        final session = await ref.read(chatRepositoryProvider).createSession();
        sessionId = session.id;
        if (mounted) {
          setState(() {
            _sessionId = session.id;
            _sessionTitle = session.title;
          });
        }
        ref.invalidate(chatSessionsProvider);
      }
      final turn = await ref
          .read(chatRepositoryProvider)
          .send(
            sessionId,
            content,
            clientRequestId: _pendingRequestId,
            personalContext: personalContext,
            personalContextConsent: sharingAllowed,
          );
      if (!mounted) return;
      setState(() {
        _sessionId = turn.sessionId;
        _messages = [..._messages, turn.userMessage, turn.assistantMessage];
        _sending = false;
        _pendingRequestId = null;
        _pendingRequestContent = null;
      });
      _messageController.clear();
      ref.invalidate(chatSessionsProvider);
      if (shouldScroll) _scrollToEnd();
    } catch (error) {
      if (!mounted) return;
      final sessionUnavailable = _isNotFound(error);
      setState(() {
        _sending = false;
        _needsKey =
            error is ChatException &&
            (error.code == ChatError.notConfigured ||
                error.code == ChatError.authentication);
        _conversationUnavailable = sessionUnavailable;
        _retryableMessage = !sessionUnavailable;
        if (sessionUnavailable) {
          _sessionId = null;
          _sessionTitle = null;
        }
        _errorMessage = sessionUnavailable
            ? '${_errorText(error)} Your draft remains in the input; start '
                  'a new conversation to continue.'
            : '${_errorText(error)} Your message is still in the input; '
                  'retrying is safe.';
      });
    }
  }

  Future<bool> _requestPersonalContextConsent(
    PersonalContextSelection selection,
  ) async {
    final categories = selection.categories
        .map(_contextCategoryLabel)
        .join(', ');
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Share selected health records?'),
            content: Text(
              'To answer this question about your records, MediMate can send '
              'only relevant $categories to Google Gemini. This information '
              'leaves this device. Only profile fields directly requested '
              'may be included; complete prescription images are never sent '
              'as ordinary chat context. You can decline and continue with '
              'general chat, or turn sharing off later in Assistant settings.',
            ),
            actions: [
              TextButton(
                key: const Key('personal-context-decline'),
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Not now'),
              ),
              FilledButton(
                key: const Key('personal-context-accept'),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Allow sharing'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _showPersonalContextSettings() async {
    final store = ref.read(personalContextConsentStoreProvider);
    var sharingEnabled = await store.isEnabled();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Personal record sharing'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'When enabled, only records relevant to a personal question '
                'may be sent to Google Gemini. This can include medicines, '
                'allergies, conditions, schedules, and dose history. Your '
                'profile fields are included only when directly requested; '
                'complete prescription images are not shared by ordinary chat.',
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('personal-context-sharing-toggle'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow personal record sharing'),
                value: sharingEnabled,
                onChanged: (value) async {
                  try {
                    await store.setEnabled(value);
                    setDialogState(() => sharingEnabled = value);
                  } catch (_) {
                    if (mounted) {
                      setState(
                        () => _errorMessage = 'Could not save the personal record sharing setting.',
                      );
                    }
                  }
                },
              ),
              const Text(
                'General chat and local medication features remain available '
                'when sharing is off.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _retryHistory() async {
    final sessionId = _sessionId;
    if (sessionId == null) return;
    setState(() {
      _loadingHistory = true;
      _historyLoadFailed = false;
      _errorMessage = null;
    });
    try {
      final messages = await ref
          .read(chatRepositoryProvider)
          .messages(sessionId);
      if (!mounted) return;
      setState(() {
        _messages = messages;
        _loadingHistory = false;
      });
      _scrollToEnd();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingHistory = false;
        _conversationUnavailable = _isNotFound(error);
        _historyLoadFailed = !_conversationUnavailable;
        if (_conversationUnavailable) {
          _sessionId = null;
          _sessionTitle = null;
        }
        _errorMessage = _errorText(error);
      });
    }
  }

  Future<void> _renameSession(ChatSessionSummary session) async {
    final controller = TextEditingController(text: session.title);
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename conversation'),
        content: TextField(
          key: const Key('chat-rename-input'),
          controller: controller,
          maxLength: 120,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Conversation title'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save title'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (title == null || !mounted) return;
    try {
      final updated = await ref
          .read(chatRepositoryProvider)
          .renameSession(session.id, title);
      ref.invalidate(chatSessionsProvider);
      if (mounted && _sessionId == updated.id) {
        setState(() => _sessionTitle = updated.title);
      }
    } catch (error) {
      if (mounted) setState(() => _errorMessage = _errorText(error));
    }
  }

  Future<void> _deleteSession(ChatSessionSummary session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete conversation?'),
        content: const Text(
          'This permanently deletes the conversation and its messages from '
          'this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('chat-delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete conversation'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(chatRepositoryProvider).deleteSession(session.id);
      ref.invalidate(chatSessionsProvider);
      if (_sessionId == session.id) {
        setState(() {
          _sessionId = null;
          _sessionTitle = null;
          _messages = [];
          _pendingRequestId = null;
          _pendingRequestContent = null;
          _errorMessage = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _errorMessage = _errorText(error));
    }
  }

  Future<void> _clearHistory() async {
    final sessionId = _sessionId;
    if (sessionId == null || _sending) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear conversation history?'),
        content: const Text(
          'All messages in this conversation will be permanently deleted '
          'from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('chat-clear-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear history'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(chatRepositoryProvider).clearMessages(sessionId);
      ref.invalidate(chatSessionsProvider);
      setState(() {
        _messages = [];
        _pendingRequestId = null;
        _pendingRequestContent = null;
        _errorMessage = null;
      });
    } catch (error) {
      if (mounted) setState(() => _errorMessage = _errorText(error));
    }
  }

  void _retryStoredMessage(ChatMessage message) {
    if (_sending || message.clientRequestId == null) return;
    _messageController
      ..text = message.content
      ..selection = TextSelection.collapsed(offset: message.content.length);
    _pendingRequestId = message.clientRequestId;
    _pendingRequestContent = message.content;
    _send();
  }

  void _showHistory() {
    if (_sending) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.72,
          child: Consumer(
            builder: (context, ref, _) {
              final sessions = ref.watch(chatSessionsProvider);
              return sessions.when(
                loading: () =>
                    const LoadingView(label: 'Loading saved conversations'),
                error: (error, _) => ErrorView(
                  message:
                      'Could not load saved conversations: '
                      '${_errorText(error)}',
                  onRetry: () => ref.invalidate(chatSessionsProvider),
                ),
                data: (items) {
                  if (items.isEmpty) {
                    return const EmptyState(
                      icon: Icons.forum_outlined,
                      title: 'No saved conversations',
                      message:
                          'New conversations will appear here and remain '
                          'available after you leave the Assistant.',
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        child: Text(
                          'Conversation history',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: () async =>
                              ref.invalidate(chatSessionsProvider),
                          child: ListView.separated(
                            itemCount: items.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1, indent: 72),
                            itemBuilder: (context, index) {
                              final session = items[index];
                              return ListTile(
                                leading: const CircleAvatar(
                                  child: Icon(Icons.chat_bubble_outline),
                                ),
                                title: Text(
                                  session.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${session.messageCount} messages · '
                                  '${_formatDate(session.updatedAt)}',
                                ),
                                selected: session.id == _sessionId,
                                trailing: PopupMenuButton<String>(
                                  tooltip: 'Conversation options',
                                  onSelected: (action) {
                                    Navigator.of(sheetContext).pop();
                                    if (action == 'rename') {
                                      _renameSession(session);
                                    } else {
                                      _deleteSession(session);
                                    }
                                  },
                                  itemBuilder: (context) => const [
                                    PopupMenuItem(
                                      value: 'rename',
                                      child: Text('Rename'),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Delete'),
                                    ),
                                  ],
                                ),
                                onTap: _sending
                                    ? null
                                    : () {
                                        Navigator.of(sheetContext).pop();
                                        _openSession(session);
                                      },
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  void _showKnowledgeBase() {
    if (_sending) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const KnowledgeBaseScreen()),
    );
  }

  bool get _isNearBottom {
    if (!_scrollController.hasClients) return true;
    final position = _scrollController.position;
    return position.maxScrollExtent - position.pixels < 160;
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final sessions = ref.watch(chatSessionsProvider);
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('AI assistant'),
            if (_sessionTitle case final title?)
              Text(
                title,
                style: Theme.of(context).textTheme.labelSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('chat-knowledge-base'),
            tooltip: 'Local knowledge base',
            onPressed: _showKnowledgeBase,
            icon: const Icon(Icons.menu_book_outlined),
          ),
          IconButton(
            key: const Key('personal-context-settings'),
            tooltip: 'Personal record sharing',
            onPressed: _showPersonalContextSettings,
            icon: const Icon(Icons.health_and_safety_outlined),
          ),
          IconButton(
            tooltip: 'Conversation history',
            onPressed: _showHistory,
            icon: const Icon(Icons.history),
          ),
          if (_sessionId != null)
            IconButton(
              key: const Key('chat-clear-history'),
              tooltip: 'Clear conversation history',
              onPressed: _sending ? null : _clearHistory,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          IconButton(
            tooltip: 'New conversation',
            onPressed: _sending ? null : _newConversation,
            icon: const Icon(Icons.add_comment_outlined),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (sessions.hasError)
            _InlineNotice(
              message: 'Saved conversations could not be refreshed.',
              actionLabel: 'Retry',
              onPressed: () => ref.invalidate(chatSessionsProvider),
            ),
          Expanded(
            child: _loadingHistory
                ? const LoadingView(label: 'Loading conversation')
                : _messages.isEmpty
                ? Column(
                    children: [
                      Expanded(
                        child: _EmptyConversation(
                          suggestions: _suggestions,
                          onSuggestionSelected: (question) {
                            _messageController.text = question;
                            _messageController.selection =
                                TextSelection.collapsed(
                                  offset: question.length,
                                );
                            _messageFocusNode.requestFocus();
                          },
                        ),
                      ),
                      if (_sending) const _TypingIndicator(),
                    ],
                  )
                : ListView.builder(
                    key: const Key('chat-message-list'),
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    itemCount: _messages.length + (_sending ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) {
                        return const _TypingIndicator();
                      }
                      final message = _messages[index];
                      return _MessageBubble(
                        message: message,
                        onRetry:
                            message.role == 'user' &&
                                message.processingStatus == 'failed'
                            ? () => _retryStoredMessage(message)
                            : null,
                      );
                    },
                  ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 8, 18, 4),
            child: Text(
              'Messages and relevant document excerpts go to Gemini. Local '
              'health records are shared only with your permission.',
              key: Key('chat-privacy-notice'),
              textAlign: TextAlign.center,
            ),
          ),
          if (_errorMessage != null)
            _InlineNotice(
              message: _errorMessage!,
              actionLabel: _retryableMessage && _needsKey
                  ? 'Open Settings'
                  : _retryableMessage
                  ? 'Retry'
                  : _historyLoadFailed
                  ? 'Reload'
                  : _conversationUnavailable
                  ? 'New chat'
                  : null,
              onPressed: _retryableMessage && _needsKey
                  ? () => context.push('/settings')
                  : _retryableMessage
                  ? _send
                  : _historyLoadFailed
                  ? _retryHistory
                  : _conversationUnavailable
                  ? _newConversation
                  : null,
              prominent: true,
            ),
          _Composer(
            controller: _messageController,
            focusNode: _messageFocusNode,
            sending: _sending,
            enabled: !_loadingHistory,
            onSend: _send,
          ),
          if (_messages.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
              child: Text(
                'Information only—not a diagnosis or professional advice.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  String _contextCategoryLabel(PersonalContextKind kind) => switch (kind) {
    PersonalContextKind.profile => 'the profile details you asked about',
    PersonalContextKind.medications => 'current medication records',
    PersonalContextKind.allergies => 'recorded allergies',
    PersonalContextKind.conditions => 'recorded conditions',
    PersonalContextKind.schedules => 'active schedules',
    PersonalContextKind.todayDoses => 'today’s dose records',
    PersonalContextKind.doseHistory => 'recent dose history',
    PersonalContextKind.upcomingDoses => 'upcoming dose records',
  };
}

class _EmptyConversation extends StatelessWidget {
  const _EmptyConversation({
    required this.suggestions,
    required this.onSuggestionSelected,
  });

  final List<String> suggestions;
  final ValueChanged<String> onSuggestionSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      children: [
        const SizedBox(height: 12),
        Icon(Icons.health_and_safety_outlined, size: 44, color: colors.primary),
        const SizedBox(height: 14),
        Text(
          'Ask a health question',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          'Ask about medicine directions, side effects, or health terms. '
          'Not for diagnosis or prescriptions.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: colors.onSurfaceVariant, height: 1.4),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final suggestion in suggestions)
              ActionChip(
                key: Key('chat-suggestion-${suggestions.indexOf(suggestion)}'),
                onPressed: () => onSuggestionSelected(suggestion),
                label: Text(suggestion),
              ),
          ],
        ),
      ],
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.enabled,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final bool enabled;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              key: const Key('chat-message-input'),
              controller: controller,
              focusNode: focusNode,
              minLines: 1,
              maxLines: 5,
              maxLength: 4000,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              enabled: enabled && !sending,
              decoration: const InputDecoration(
                hintText: 'Ask a question',
                counterText: '',
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('chat-send-button'),
            onPressed: enabled && !sending ? onSend : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size(52, 52),
              padding: EdgeInsets.zero,
            ),
            child: sending
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded),
          ),
        ],
      ),
    ),
  );
}

class _TypingIndicator extends StatelessWidget {
  const _TypingIndicator();

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      key: const Key('chat-typing-indicator'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 10),
          Text('Preparing a response…'),
        ],
      ),
    ),
  );
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, this.onRetry});

  final ChatMessage message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    final colors = Theme.of(context).colorScheme;
    final surfaceColor = isUser ? colors.primaryContainer : colors.surface;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Card(
          color: surfaceColor,
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isUser && message.content.trim().isEmpty)
                  const Text('The assistant returned an empty response.')
                else if (isUser)
                  SelectableText(message.content)
                else
                  MarkdownBody(
                    data: message.content,
                    selectable: true,
                    styleSheet: MarkdownStyleSheet(
                      p: Theme.of(context).textTheme.bodyMedium,
                      pPadding: EdgeInsets.zero,
                    ),
                  ),
                if (!isUser && message.safetyNotice != null)
                  _SafetyNotice(notice: message.safetyNotice!),
                if (!isUser && message.sources.isNotEmpty)
                  _KnowledgeSources(sources: message.sources),
                if (isUser && message.processingStatus == 'failed') ...[
                  const SizedBox(height: 8),
                  Text(
                    'Not sent. This message is saved on this device.',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  if (onRetry != null)
                    TextButton(
                      key: Key('retry-chat-message-${message.id}'),
                      onPressed: onRetry,
                      child: const Text('Retry'),
                    ),
                ],
                if (!isUser) ...[
                  const SizedBox(height: 8),
                  _GeminiResponseLabel(message: message),
                ],
                const SizedBox(height: 8),
                Text(
                  _formatTime(message.createdAt),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GeminiResponseLabel extends StatelessWidget {
  const _GeminiResponseLabel({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final label = message.isEmergency
        ? 'Local emergency guidance · no knowledge-base sources used'
        : message.knowledgeFound
        ? 'Gemini response · local excerpts supplied (unverified)'
        : message.ragPerformed
        ? 'Gemini response · no relevant local source found'
        : 'Gemini response · local retrieval not used';
    final icon = message.isEmergency
        ? Icons.health_and_safety_outlined
        : Icons.info_outline;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KnowledgeSources extends StatelessWidget {
  const _KnowledgeSources({required this.sources});

  final List<KnowledgeSource> sources;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: const Key('chat-source-details'),
    tilePadding: EdgeInsets.zero,
    title: Text('Local reference excerpts (${sources.length})'),
    children: [
      for (final source in sources)
        ListTile(
          title: Text('[${source.citationId}] ${source.title}'),
          subtitle: Text(
            [
              source.sourceName,
              if (source.jurisdiction != null)
                'Jurisdiction: ${source.jurisdiction}',
              if (source.publicationDate != null)
                'Publication date: ${source.publicationDate}',
              if (source.heading != null) 'Section: ${source.heading}',
              if (source.sourceUrl != null) source.sourceUrl!,
              if (source.license != null) 'License: ${source.license}',
              source.content,
              'Imported source details and content are not verified.',
            ].join('\n'),
          ),
          isThreeLine: true,
        ),
    ],
  );
}

class _SafetyNotice extends StatelessWidget {
  const _SafetyNotice({required this.notice});

  final String notice;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const Key('chat-safety-notice'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.error),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: colors.error),
          const SizedBox(width: 9),
          Expanded(
            child: SelectableText(
              notice,
              style: TextStyle(
                color: colors.onErrorContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    required this.message,
    this.actionLabel,
    this.onPressed,
    this.prominent = false,
  });

  final String message;
  final String? actionLabel;
  final VoidCallback? onPressed;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: prominent ? colors.errorContainer : colors.surfaceContainerHigh,
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: prominent ? colors.onErrorContainer : colors.onSurface,
              ),
            ),
          ),
          if (actionLabel != null && onPressed != null)
            TextButton(onPressed: onPressed, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

String _errorText(Object error) {
  if (error is ChatException) return error.message;
  return chatErrorMessage(error);
}

bool _isNotFound(Object error) =>
    error is ChatException && error.code == ChatError.conversationNotFound;

String _newRequestId() {
  final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}

String _formatTime(DateTime value) {
  final local = value.toLocal();
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final period = local.hour < 12 ? 'AM' : 'PM';
  return '$hour:$minute $period · ${local.day}/${local.month}/${local.year}';
}

String _formatDate(DateTime value) {
  final local = value.toLocal();
  return '${local.day}/${local.month}/${local.year}';
}
