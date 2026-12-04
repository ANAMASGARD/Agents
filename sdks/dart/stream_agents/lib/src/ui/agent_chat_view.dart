import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:stream_agents_core/stream_agents_core.dart';
import 'package:stream_agents/src/state/state.dart';
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';

import '_stream_theme_scope.dart';
import 'agent_builders.dart';

/// Drop-in chat screen powered by an [AISessionController] and [AIConversationView].
///
/// Renders the conversation transcript, typing activity, optional starter suggestions,
/// reconnecting/error banners, and a message composer with an optional voice handoff button.
/// Every visual region can be customized via slot builders while keeping state management inside
/// [controller].
///
/// Works out of the box inside a plain [MaterialApp] without requiring manual [StreamTheme]
/// registration.
class AgentChatView extends StatelessWidget {
  /// Creates an [AgentChatView] driven by [controller].
  const AgentChatView({
    super.key,
    required this.controller,
    this.starters,
    this.emptyBuilder,
    this.headerBuilder,
    this.footerBuilder,
    this.errorBuilder,
    this.composerBuilder,
    this.reconnectingBuilder,
    this.onVoicePressed,
    this.uiHost,
    this.showReconnectingBanner = true,
    this.showErrorBanner = true,
    this.enableSpeechToText = false,
    this.padding = const EdgeInsets.fromLTRB(16, 0, 16, 16),
    this.onAttachmentTap,
    this.onTapLink,
  });

  /// Session controller managing the conversation, composer, connection status, and errors.
  final AISessionController controller;

  /// Optional quick-reply starter prompts shown above the composer while the conversation is
  /// empty. Tapping a starter sends it through [AISessionController.send].
  final List<String>? starters;

  /// Optional builder for the centered empty state when the conversation has no messages.
  final WidgetBuilder? emptyBuilder;

  /// Optional header widget placed above the conversation list.
  final Widget Function(BuildContext context, AISessionSnapshot snapshot)? headerBuilder;

  /// Optional footer widget placed beneath the latest turn (or empty state) inside
  /// [AIConversationView].
  ///
  /// When omitted, displays [AITypingIndicatorView] while the agent reports live activity.
  final Widget Function(BuildContext context, AISessionSnapshot snapshot)? footerBuilder;

  /// Optional custom error banner builder invoked when [showErrorBanner] is `true` and an error
  /// is active.
  final Widget Function(BuildContext context, AgentsException error, VoidCallback retry)?
  errorBuilder;

  /// Optional custom composer replacing the default [ChatComposer.conversation] bar.
  final Widget Function(BuildContext context, AISessionSnapshot snapshot)? composerBuilder;

  /// Optional custom reconnecting banner builder invoked when [showReconnectingBanner] is `true`
  /// and [AISessionSnapshot.isReconnecting] is `true`.
  final Widget Function(BuildContext context, AISessionSnapshot snapshot)? reconnectingBuilder;

  /// Optional callback invoked when the user taps the voice handoff button beside the composer.
  ///
  /// When `null`, no voice button is shown.
  final VoidCallback? onVoicePressed;

  /// Optional generated UI host forwarded to [AIConversationView].
  ///
  /// Defaults to [AISessionController.uiHost].
  final AIUIHost? uiHost;

  /// Whether to display a reconnecting status banner when the session socket drops.
  final bool showReconnectingBanner;

  /// Whether to display an error banner when session or send errors occur.
  final bool showErrorBanner;

  /// Whether the default [ChatComposer] enables built-in speech-to-text dictation.
  final bool enableSpeechToText;

  /// Content padding forwarded to [AIConversationView].
  final EdgeInsets padding;

  /// Optional attachment tap handler forwarded to [AIConversationView].
  final ValueChanged<AIMessageAttachment>? onAttachmentTap;

  /// Optional markdown link tap handler forwarded to [AIConversationView].
  final MarkdownTapLinkCallback? onTapLink;

  AgentsException? _resolveError(AISessionSnapshot snapshot) {
    if (snapshot.error case final sessionError?) return sessionError;
    final conversationError = snapshot.conversation.error;
    if (conversationError == null) return null;
    // ignore: invalid_use_of_internal_member
    return AgentsException.reporting(conversationError);
  }

  void _retry(AISessionSnapshot snapshot) {
    if (snapshot.conversation.error != null) {
      snapshot.conversation.retry();
      return;
    }
    unawaited(controller.retryOpen());
  }

  @override
  Widget build(BuildContext context) {
    return EnsureStreamTheme(
      child: AgentSessionBuilder(
        controller: controller,
        builder: (context, snapshot, _) {
          final conversation = snapshot.conversation;
          final activeError = _resolveError(snapshot);
          final activity = conversation.activity;
          final effectiveStarters = starters;
          final showStarters =
              effectiveStarters != null &&
              effectiveStarters.isNotEmpty &&
              snapshot.messages.isEmpty &&
              conversation.pendingMessage == null &&
              !snapshot.isOpening &&
              snapshot.canSend;

          final Widget? conversationFooter;
          if (footerBuilder case final buildFooter?) {
            conversationFooter = buildFooter(context, snapshot);
          } else if (snapshot.status.isAnswering && activity?.text != null) {
            conversationFooter = AITypingIndicatorView(text: activity!.text!);
          } else {
            conversationFooter = null;
          }

          final showInitialLoader =
              snapshot.isOpening && snapshot.messages.isEmpty && !snapshot.canSend;

          return Column(
            children: [
              if (headerBuilder case final buildHeader?) buildHeader(context, snapshot),
              if (showReconnectingBanner && snapshot.isReconnecting)
                reconnectingBuilder?.call(context, snapshot) ?? const _DefaultReconnectingBanner(),
              Expanded(
                child: showInitialLoader
                    ? const Center(child: CircularProgressIndicator.adaptive())
                    : AIConversationView.conversation(
                        conversation: conversation,
                        ui: uiHost ?? controller.uiHost,
                        footer: conversationFooter,
                        emptyContent: emptyBuilder?.call(context),
                        padding: padding,
                        onAttachmentTap: onAttachmentTap,
                        onTapLink: onTapLink,
                      ),
              ),
              if (showStarters)
                AISuggestionsView(
                  suggestions: effectiveStarters,
                  onSuggestionSelected: (text) => unawaited(controller.send(text)),
                ),
              if (showErrorBanner && activeError != null)
                errorBuilder?.call(context, activeError, () => _retry(snapshot)) ??
                    _DefaultErrorBanner(error: activeError, onRetry: () => _retry(snapshot)),
              if (composerBuilder case final buildComposer?)
                buildComposer(context, snapshot)
              else
                SafeArea(
                  top: false,
                  child: IgnorePointer(
                    ignoring: !snapshot.canSend,
                    child: Opacity(
                      opacity: snapshot.canSend ? 1 : 0.5,
                      child: _DefaultComposerRow(
                        conversation: conversation,
                        enableSpeechToText: enableSpeechToText,
                        onVoicePressed: onVoicePressed,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _DefaultComposerRow extends StatelessWidget {
  const _DefaultComposerRow({
    required this.conversation,
    required this.enableSpeechToText,
    required this.onVoicePressed,
  });

  final AIConversation<AIMessage> conversation;
  final bool enableSpeechToText;
  final VoidCallback? onVoicePressed;

  @override
  Widget build(BuildContext context) {
    final composer = ChatComposer.conversation(
      conversation: conversation,
      enableSpeechToText: enableSpeechToText,
    );
    final voiceCallback = onVoicePressed;
    if (voiceCallback == null) return composer;

    final colors = context.streamColorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: composer),
        Padding(
          padding: EdgeInsets.only(right: context.streamSpacing.md),
          child: Material(
            color: colors.accentPrimary,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: IconButton(
              tooltip: 'Start voice',
              icon: Icon(Icons.graphic_eq_rounded, color: colors.textOnAccent),
              onPressed: voiceCallback,
            ),
          ),
        ),
      ],
    );
  }
}

class _DefaultReconnectingBanner extends StatelessWidget {
  const _DefaultReconnectingBanner();

  @override
  Widget build(BuildContext context) {
    final colors = context.streamColorScheme;
    final textTheme = context.streamTextTheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        color: colors.backgroundSurfaceSubtle,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 8,
          children: [
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator.adaptive(strokeWidth: 2),
            ),
            Text(
              'Reconnecting…',
              style: textTheme.captionDefault.copyWith(color: colors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _DefaultErrorBanner extends StatelessWidget {
  const _DefaultErrorBanner({required this.error, required this.onRetry});

  final AgentsException error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.streamColorScheme;
    final textTheme = context.streamTextTheme;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.backgroundSurfaceSubtle,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.accentError.withValues(alpha: 0.4)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              spacing: 8,
              children: [
                Icon(Icons.error_outline_rounded, size: 18, color: colors.accentError),
                Expanded(
                  child: Text(
                    error.message,
                    style: textTheme.captionDefault.copyWith(color: colors.accentError),
                  ),
                ),
                TextButton(onPressed: onRetry, child: const Text('Retry')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
