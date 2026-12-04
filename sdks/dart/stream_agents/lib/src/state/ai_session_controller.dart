// Sibling Flutter package bridging internal hooks in stream_agents_core.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:stream_agents/src/chat/chat.dart';
import 'package:stream_agents_core/stream_agents_core.dart';
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';

import 'ai_voice_controller.dart';

/// Unified Flutter state holder for a Stream Agents conversation (chat + voice handoff).
///
/// Creates [conversation] and [composer] synchronously so widgets can render on frame 1 without
/// awaiting a `Future<AIConversation>`, then transparently opens and binds the underlying
/// [AgentSession] and [AgentTransport] in one of three modes:
///
/// * **Eager** (`lazy: false`, `sessionId: null`): opens immediately on construction (unless
///   `autoOpen: false`).
/// * **Lazy** (`lazy: true`, `sessionId: null`): waits until the user starts drafting in
///   [composer], sends a message, triggers a UI action, or starts [voice]; deletes an unused
///   session on [close]/[dispose] so empty chats never pollute history.
/// * **Progressive attach** (`sessionId != null`): attaches with `start: false`, opens the Stream
///   Chat channel transport immediately so history renders right away, and connects the session
///   socket in parallel.
final class AISessionController extends ChangeNotifier {
  /// Creates a session controller backed by [agents].
  AISessionController({
    required this._agents,
    this._agent,
    this._sessionId,
    this._options = const SessionOptions(),
    this._lazy = false,
    bool? autoOpen,
    AIConversationActions actions = AIConversationActions.rate,
    ChatComposerController? composer,
    this._onSignIn,
    this._requestBuilder,
    this._onRate,
    this._uiHost,
    this._onSessionStarted,
  }) : _ownsComposer = composer == null,
       _composer = composer ?? ChatComposerController() {
    final shouldAutoOpen = autoOpen ?? (!_lazy || _sessionId != null);
    _activeSessionId = ValueNotifier<String?>(_sessionId);
    _isOpening = ValueNotifier<bool>(shouldAutoOpen);

    _approver = _createApprover();
    _deferredTransport = _DeferredAgentTransport(this);
    _conversation = AIConversation<AgentMessage>(
      transport: _deferredTransport,
      composer: _composer,
      approver: _approver,
      actions: actions,
    );
    _conversation.addListener(_onConversationChanged);

    if (_lazy && _sessionId == null) {
      _composer.addListener(_onComposerChanged);
    }

    voice = AIVoiceController.attached(openSession: _openForVoice, ownsSession: false);

    if (shouldAutoOpen) {
      unawaited(open().then<void>((_) {}, onError: (Object _) {}));
    }
  }

  final StreamAgents _agents;
  final String? _agent;
  final String? _sessionId;
  final SessionOptions _options;
  final bool _lazy;
  final Future<bool> Function(String url)? _onSignIn;
  final AgentRequestOptions Function(AIConversationRequest<AgentMessage> request)? _requestBuilder;
  final Future<void> Function(AgentMessage reply, AIMessageRating? rating)? _onRate;
  final AIUIHost? _uiHost;
  final ValueChanged<String>? _onSessionStarted;
  final bool _ownsComposer;
  final ChatComposerController _composer;

  late final AIToolApprover? _approver;
  late final _DeferredAgentTransport _deferredTransport;
  late final AIConversation<AgentMessage> _conversation;

  /// First-class voice controller attached to this session for seamless chat-to-voice handoff.
  late final AIVoiceController voice;

  late final ValueNotifier<String?> _activeSessionId;
  late final ValueNotifier<bool> _isOpening;
  final _isConnected = ValueNotifier<bool>(false);
  final _isReconnecting = ValueNotifier<bool>(false);
  final _error = ValueNotifier<AgentsException?>(null);
  final _pendingApprovals = ValueNotifier<List<ToolApprovalRequest>>(const []);

  final _sessionSubscriptions = <StreamSubscription<Object?>>[];

  AgentSession? _session;
  AgentTransport? _transport;
  Future<AgentSession>? _opening;
  Future<void>? _closing;
  Completer<void>? _pendingSendWaiter;

  AgentsException? _openError;
  AgentsException? _sendError;
  AgentsException? _actionError;
  AgentsException? _sessionFailure;

  bool _used = false;
  bool _announcedSession = false;
  bool _restoringDraft = false;
  int _stops = 0;
  bool _closed = false;
  bool _disposed = false;

  /// The synchronous [AIConversation] driving Stream Chat AI conversation views.
  AIConversation<AgentMessage> get conversation => _conversation;

  /// The composer controller shared with [conversation].
  ChatComposerController get composer => _composer;

  /// Optional generated UI host associated with this session.
  AIUIHost? get uiHost => _uiHost;

  /// The underlying [AgentSession], once opened, or null.
  AgentSession? get session => _session;

  /// Active session id: non-null immediately for an attached session, upon open for an eager new
  /// session, or once a lazy session has been used (message sent, UI action sent, or voice
  /// started).
  ValueListenable<String?> get activeSessionId => _activeSessionId;

  /// Whether the controller is initially opening the session or loading an existing session's
  /// channel messages.
  ValueListenable<bool> get isOpening => _isOpening;

  /// Whether the underlying session socket is currently connected.
  ValueListenable<bool> get isConnected => _isConnected;

  /// Whether the session socket dropped and is reconnecting.
  ValueListenable<bool> get isReconnecting => _isReconnecting;

  /// Unified error covering open, send, photo validation, UI action, and session failures.
  ValueListenable<AgentsException?> get error => _error;

  /// Pending client tool approval requests waiting on the session.
  ValueListenable<List<ToolApprovalRequest>> get pendingApprovals => _pendingApprovals;

  /// Whether the user can send a message right now.
  ///
  /// False once closed or while an existing session is still loading initial messages.
  bool get canSend => !_closed && (_sessionId == null || _session != null);

  /// Opens the session and transport idempotently (single-flight).
  ///
  /// Throws [AIConversationCancelledException] if the controller has already been closed.
  Future<AgentSession> open() {
    _checkNotClosed();
    if (_session case final existing?) return Future<AgentSession>.value(existing);
    if (_opening case final inFlight?) return inFlight;

    late final Future<AgentSession> tracked;
    tracked = _doOpen().whenComplete(() {
      if (identical(_opening, tracked)) {
        _opening = null;
      }
    });
    _opening = tracked;
    return tracked;
  }

  /// Retries opening the session after a failure, publishing any new failure to [error].
  Future<void> retryOpen() async {
    if (_closed || _disposed) return;
    _openError = null;
    _syncDerivedState();
    try {
      await open();
    } on Object {
      // Failure has already been published to [error].
    }
  }

  /// Sends [text] (with optional [attachments] and [chatOption]) through [conversation].
  Future<void> send(
    String text, {
    List<XFile> attachments = const [],
    ChatOption? chatOption,
  }) async {
    if (_closed || _disposed || !canSend) return;
    if (text.trim().isEmpty && attachments.isEmpty) return;
    _completePendingSendWaiter();
    final waiter = Completer<void>();
    _pendingSendWaiter = waiter;
    _conversation.send(text, attachments: attachments, chatOption: chatOption);
    await waiter.future;
  }

  void _completePendingSendWaiter() {
    final waiter = _pendingSendWaiter;
    _pendingSendWaiter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete();
    }
  }

  /// Sends a generated UI [action] once no reply is generating.
  ///
  /// Opens the session if lazy, marks it used, and publishes any error to [error].
  Future<void> sendUIAction(AIUIAction action) async {
    if (_closed || _disposed) return;
    _actionError = null;
    _syncDerivedState();
    try {
      final session = await open();
      if (_closed || _disposed) return;
      _markUsed(session.id);
      await _transport!.sendUIAction(action);
    } on AIConversationCancelledException {
      return;
    } on Object catch (error) {
      if (_closed || _disposed) return;
      _actionError = AgentsException.reporting(error);
      _syncDerivedState();
      rethrow;
    }
  }

  /// Stops the reply in flight and cancels any pending send still awaiting [open].
  Future<void> stop() async {
    if (_disposed) return;
    if (_conversation.status.isAnswering) {
      _conversation.stop();
      return;
    }
    await _deferredTransport.stop();
  }

  /// Closes the transport and underlying session, deleting an unused lazy session if one was
  /// pre-opened.
  Future<void> close() => _closing ??= _doClose();

  Future<AgentSession> _openForVoice() async {
    final session = await open();
    _checkNotClosed();
    _markUsed(session.id);
    return session;
  }

  Future<AgentSession> _doOpen() async {
    _openError = null;
    _batchUpdate(() {
      var changed = false;
      if (_set(_isOpening, true)) changed = true;
      if (_set(_error, _computeError())) changed = true;
      return changed;
    });

    AgentSession? created;
    try {
      final AgentSession session;
      if (_sessionId case final id?) {
        session = await _agents.sessions.attach(id, tools: _options.tools, start: false);
      } else if (_agent case final agent?) {
        session = await _agents.agent(agent).chat(_options);
      } else {
        session = await _agents.chat(_options);
      }
      created = session;

      if (_closed) {
        await _discardSession(session);
        throw const AIConversationCancelledException();
      }

      // For an existing session, start the socket in parallel while opening the chat channel.
      final Future<void>? watching = _sessionId != null ? (session.start()..ignore()) : null;

      // Release any transport left over from a prior progressive attach whose socket failed.
      _transport?.disconnect();
      _transport = null;

      final AgentTransport transport;
      try {
        transport = await AgentTransport.open(
          session,
          requestBuilder: _requestBuilder,
          onRate: _onRate,
        );
      } on Object {
        unawaited(_discardSession(session));
        rethrow;
      }

      if (_closed) {
        transport.disconnect();
        await _discardSession(session);
        throw const AIConversationCancelledException();
      }

      _transport = transport;
      _deferredTransport.attach(transport);
      // Channel messages are now available for progressive attach.
      _batchUpdate(() => _set(_isOpening, false));

      if (watching != null) {
        await watching;
      }

      if (_closed) {
        transport.disconnect();
        _transport = null;
        await _discardSession(session);
        throw const AIConversationCancelledException();
      }

      _session = session;
      _followSession(session);

      if (_sessionId == null && !_lazy) {
        _announceSession(session.id);
      }
      _syncDerivedState(forceNotify: true);
      return session;
    } on AIConversationCancelledException {
      rethrow;
    } on Object catch (error) {
      if (_closed) {
        if (created != null && _session == null) {
          unawaited(_discardSession(created));
        }
        throw const AIConversationCancelledException();
      }
      if (!_disposed) {
        _openError = AgentsException.reporting(error);
        _syncDerivedState();
      }
      rethrow;
    } finally {
      if (!_disposed) {
        _batchUpdate(() => _set(_isOpening, false));
      }
    }
  }

  Future<void> _discardSession(AgentSession session) async {
    if (_sessionId != null) {
      await session.detach().then<void>((_) {}, onError: (Object _) {});
      return;
    }
    await session.close().then<void>((_) {}, onError: (Object _) {});
    await _agents.sessions.delete(session.id).then<void>((_) {}, onError: (Object _) {});
  }

  void _followSession(AgentSession session) {
    _cancelSessionSubscriptions();
    _sessionSubscriptions
      ..add(session.isConnected.stream.listen((_) => _syncDerivedState()))
      ..add(
        session.failure.stream.listen((failure) {
          _sessionFailure = failure;
          _syncDerivedState();
        }),
      )
      ..add(session.conversation.stream.listen((_) => _syncDerivedState()))
      ..add(
        session.approvals.stream.listen((approvals) {
          _batchUpdate(
            () => _set(_pendingApprovals, List<ToolApprovalRequest>.unmodifiable(approvals)),
          );
        }),
      );
    _sessionFailure = session.failure.value;
    _batchUpdate(
      () =>
          _set(_pendingApprovals, List<ToolApprovalRequest>.unmodifiable(session.approvals.value)),
    );
  }

  void _cancelSessionSubscriptions() {
    for (final subscription in _sessionSubscriptions) {
      unawaited(subscription.cancel());
    }
    _sessionSubscriptions.clear();
  }

  void _onComposerChanged() {
    if (_closed || _disposed || _restoringDraft) return;
    if (_session != null || _opening != null) return;
    if (!_composer.hasContent) return;
    unawaited(open().then<void>((_) {}, onError: (Object _) {}));
  }

  void _onConversationChanged() {
    if (_disposed) return;
    if (_conversation.error == null && _sendError != null) {
      _sendError = null;
      _syncDerivedState();
    }
  }

  void _markUsed(String id) {
    _used = true;
    _announceSession(id);
  }

  void _announceSession(String id) {
    final shouldNotifyCallback = !_announcedSession;
    _announcedSession = true;
    _batchUpdate(() => _set(_activeSessionId, id));
    if (shouldNotifyCallback) {
      _onSessionStarted?.call(id);
    }
  }

  void _checkNotClosed() {
    if (_closed) throw const AIConversationCancelledException();
  }

  void _checkNotStopped(int stops, AIConversationRequest<AgentMessage> request) {
    _checkNotClosed();
    if (stops == _stops) return;
    _restoreDraft(request);
    throw const AIConversationCancelledException();
  }

  void _restoreDraft(
    AIConversationRequest<AgentMessage> request, {
    List<XFile> without = const [],
  }) {
    if (_disposed || _composer.hasContent) return;
    if (request.kind != AIConversationRequestKind.message) return;
    _restoringDraft = true;
    try {
      _composer.textEditingController.text = request.text;
      _composer.addAttachments(request.attachments.where((photo) => !without.contains(photo)));
      if (request.chatOption case final option?) {
        _composer.selectChatOption(option);
      }
    } finally {
      _restoringDraft = false;
    }
  }

  Future<({List<AgentImage> images, List<XFile> failed})> _encodePhotos(List<XFile> files) async {
    if (files.isEmpty) {
      return (images: const <AgentImage>[], failed: const <XFile>[]);
    }
    final encoded = List<AgentImage?>.filled(files.length, null);
    var next = 0;
    const concurrency = 3;
    Future<void> worker() async {
      while (next < files.length) {
        final index = next++;
        try {
          final single = await AgentTransport.images([files[index]]);
          if (single.isNotEmpty) {
            encoded[index] = single.first;
          }
        } on ConfigurationException {
          // Collected in `failed` below in original order.
        }
      }
    }

    await Future.wait([for (var i = 0; i < min(concurrency, files.length); i++) worker()]);
    final images = <AgentImage>[];
    final failed = <XFile>[];
    for (var i = 0; i < files.length; i++) {
      final image = encoded[i];
      if (image != null) {
        images.add(image);
      } else {
        failed.add(files[i]);
      }
    }
    return (images: images, failed: failed);
  }

  AIToolApprover? _createApprover() {
    final userId = _agents.backend.user?.id;
    if (userId == null || userId.isEmpty) return null;
    final signIn = _onSignIn;
    return AIToolApprover(
      identity: AIClientIdentity(userId: userId),
      decide: (call, decision) async {
        await open();
        await _transport!.decide(call, allowed: decision == AIToolApprovalDecision.allowed);
      },
      authorizer: signIn == null
          ? null
          : AIToolAuthorizer(
              connect: (_, url) => signIn('$url'),
              decline: (call) async => (await open()).declineLogin(call.id),
            ),
    );
  }

  AgentsException? _computeError() => _actionError ?? _sendError ?? _openError ?? _sessionFailure;

  void _syncDerivedState({bool forceNotify = false}) {
    if (_disposed) return;
    final session = _session;
    final connected = !_closed && (session?.isConnected.value ?? false);
    final ended = session != null && (session.hasStopped || session.state is Ended);
    final reconnecting =
        !_closed &&
        session != null &&
        session.isWatched &&
        !connected &&
        _sessionFailure == null &&
        !ended;
    final mergedError = _computeError();
    _batchUpdate(() {
      var changed = forceNotify;
      if (_set(_isConnected, connected)) changed = true;
      if (_set(_isReconnecting, reconnecting)) changed = true;
      if (_set(_error, mergedError)) changed = true;
      return changed;
    });
  }

  Future<void> _doClose() async {
    _closed = true;
    _completePendingSendWaiter();
    _syncDerivedState(forceNotify: true);

    if (!_disposed &&
        (voice.isJoined.value || voice.isStarting.value || voice.voiceSession != null)) {
      await voice.leave().then<void>((_) {}, onError: (Object _) {});
    }

    if (_opening case final opening?) {
      await opening.then<void>((_) {}, onError: (Object _) {});
    }

    _cancelSessionSubscriptions();
    _transport?.disconnect();
    _transport = null;

    final session = _session;
    _session = null;

    if (!_disposed) {
      _batchUpdate(() {
        var changed = false;
        if (_set(_isOpening, false)) changed = true;
        if (_set(_isConnected, false)) changed = true;
        if (_set(_isReconnecting, false)) changed = true;
        if (_set(_pendingApprovals, const <ToolApprovalRequest>[])) changed = true;
        return changed;
      });
    }

    if (session == null) return;
    await session.close().then<void>((_) {}, onError: (Object _) {});
    if (_sessionId == null && _lazy && !_used) {
      await _agents.sessions.delete(session.id).then<void>((_) {}, onError: (Object _) {});
    }
  }

  bool _set<T>(ValueNotifier<T> notifier, T next) {
    if (_disposed || notifier.value == next) return false;
    notifier.value = next;
    return true;
  }

  void _batchUpdate(bool Function() mutate) {
    if (_disposed) return;
    if (mutate() && !_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _completePendingSendWaiter();
    if (_lazy && _sessionId == null) {
      _composer.removeListener(_onComposerChanged);
    }
    _conversation.removeListener(_onConversationChanged);
    _conversation.dispose();
    if (_ownsComposer) {
      _composer.dispose();
    }
    _approver?.dispose();
    voice.dispose();
    _activeSessionId.dispose();
    _isOpening.dispose();
    _isConnected.dispose();
    _isReconnecting.dispose();
    _error.dispose();
    _pendingApprovals.dispose();
    if (!_closed) {
      unawaited(close());
    }
    super.dispose();
  }
}

final class _DeferredAgentTransport with AIConversationTransport<AgentMessage> {
  _DeferredAgentTransport(this._controller);

  final AISessionController _controller;
  AIConversationFeed<AgentMessage>? _feed;
  AgentTransport? _delegate;

  void attach(AgentTransport transport) {
    _delegate?.disconnect();
    _delegate = transport;
    if (_feed case final feed?) {
      transport.connect(feed);
    }
  }

  @override
  void connect(AIConversationFeed<AgentMessage> feed) {
    _feed = feed;
    _delegate?.connect(feed);
  }

  @override
  void disconnect() {
    _feed = null;
    _delegate?.disconnect();
    _delegate = null;
  }

  @override
  Future<void> send(AIConversationRequest<AgentMessage> request) {
    final waiter = _controller._pendingSendWaiter;
    _controller._pendingSendWaiter = null;
    return _performSend(request).whenComplete(() {
      if (waiter != null && !waiter.isCompleted) waiter.complete();
    });
  }

  Future<void> _performSend(AIConversationRequest<AgentMessage> request) async {
    _controller._checkNotClosed();
    _controller
      .._actionError = null
      .._sendError = null
      .._syncDerivedState();
    final stops = _controller._stops;
    try {
      final session = await _controller.open();
      _controller._checkNotStopped(stops, request);

      final encoded = await _controller._encodePhotos(request.attachments);
      _controller._checkNotStopped(stops, request);

      if (encoded.failed.isNotEmpty) {
        _controller._restoreDraft(request, without: encoded.failed);
        final names = encoded.failed
            .map(
              (file) => file.name.isNotEmpty
                  ? file.name
                  : (file.path.isNotEmpty ? file.path : 'attachment'),
            )
            .join(', ');
        _controller
          .._actionError = ConfigurationException(
            'Could not read $names as a photo. Send again without it.',
          )
          .._syncDerivedState();
        throw const AIConversationCancelledException();
      }

      _controller._markUsed(session.id);
      final reqOptions = _controller._requestBuilder?.call(request);
      await session.responses.create(
        request.text,
        images: encoded.images,
        maxOutputTokens: reqOptions?.maxOutputTokens,
        reasoningEffort: reqOptions?.reasoningEffort,
        uiAction: reqOptions?.uiAction,
      );
      if (stops != _controller._stops) {
        await stop();
      }
    } on AIConversationCancelledException {
      rethrow;
    } on Object catch (error) {
      if (!_controller._closed && !_controller._disposed) {
        _controller
          .._sendError = AgentsException.reporting(error)
          .._syncDerivedState();
      }
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    _controller._stops += 1;
    final session = _controller._session;
    if (session == null || !session.isWatched) return;
    try {
      session.interrupt();
    } on SocketClosedException {
      // Nothing is answering: the reply in flight stopped with the socket.
    } on StateError {
      // Session not started or already closed.
    }
  }

  @override
  Future<void> loadOlderMessages() async => _delegate?.loadOlderMessages();

  @override
  Future<void> rate(AgentMessage reply, AIMessageRating? rating) async {
    if (_delegate case final delegate?) {
      await delegate.rate(reply, rating);
      return;
    }
    await _controller._onRate?.call(reply, rating);
  }
}
