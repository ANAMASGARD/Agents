import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents/src/chat/chat.dart';
import 'package:stream_agents_core/stream_agents_core.dart';
import 'package:stream_agents/src/state/state.dart';
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';

import 'support/fake_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('AISessionController', () {
    late StateTestRouter router;
    late StreamAgents agents;

    setUp(() async {
      router = await StateTestRouter.start();
      agents = StreamAgents(url: router.url, customerId: 'acme')
        ..setUser(const StreamUser(id: 'ada'), token: () async => 'token');
    });

    tearDown(() async {
      agents.close();
      await router.close();
    });

    test(
      'eager open creates session immediately, streams replies, and keeps session on close',
      () async {
        final startedIds = <String>[];
        final controller = AISessionController(
          agents: agents,
          agent: 'support',
          lazy: false,
          requestBuilder: (request) => const AgentRequestOptions(reasoningEffort: 'high'),
          onSessionStarted: startedIds.add,
        );

        // Synchronous conversation & composer are ready on frame 1 before open finishes.
        expect(controller.conversation, isNotNull);
        expect(controller.composer, isNotNull);
        expect(controller.canSend, isTrue);

        final session = await controller.open();
        expect(session.id, 's1');
        expect(controller.session, same(session));
        expect(controller.activeSessionId.value, 's1');
        expect(controller.isOpening.value, isFalse);
        expect(controller.isConnected.value, isTrue);
        expect(controller.isReconnecting.value, isFalse);
        expect(startedIds, ['s1']);

        await controller.send('Where is my order?');
        expect(router.asked.single['text'], 'Where is my order?');
        expect(router.asked.single['reasoning_effort'], 'high');

        router.latestSocket
          ..send({'type': 'responding', 'turn_id': 't1'})
          ..send({'type': 'responded', 'turn_id': 't1', 'text': 'It arrives tomorrow.'});

        await waitUntil(
          () => controller.conversation.messages.lastOrNull?.text == 'It arrives tomorrow.',
        );

        await controller.close();
        controller.dispose();

        // Eager sessions are never deleted on close.
        expect(router.deletedIds, isEmpty);
      },
    );

    test('lazy open pre-opens on draft and deletes unused session on close', () async {
      final startedIds = <String>[];
      final controller = AISessionController(
        agents: agents,
        agent: 'support',
        lazy: true,
        onSessionStarted: startedIds.add,
      );

      await pumpEventQueue();
      expect(router.createdBodies, isEmpty);
      expect(controller.activeSessionId.value, isNull);
      expect(controller.isOpening.value, isFalse);

      // Typing into the composer warms up the session in the background.
      controller.composer.textEditingController.text = 'Draft message';
      await waitUntil(() => controller.session != null);

      expect(router.createdBodies, hasLength(1));
      // Still not marked used until a message is sent or voice starts.
      expect(controller.activeSessionId.value, isNull);
      expect(startedIds, isEmpty);

      // Closing without sending deletes the unused lazy session.
      await controller.close();
      controller.dispose();

      expect(router.deletedIds, ['s1']);
    });

    test('lazy open marks session used on send and keeps it on close', () async {
      final startedIds = <String>[];
      final controller = AISessionController(
        agents: agents,
        agent: 'support',
        lazy: true,
        onSessionStarted: startedIds.add,
      );

      await controller.send('Hello Juno');
      expect(controller.activeSessionId.value, 's1');
      expect(startedIds, ['s1']);
      expect(router.asked.single['text'], 'Hello Juno');

      await controller.close();
      controller.dispose();

      expect(router.deletedIds, isEmpty);
    });

    test('progressive attach loads existing session via GET and supports retryOpen', () async {
      router.failGet = true;
      final controller = AISessionController(agents: agents, sessionId: 'existing-42');

      expect(controller.activeSessionId.value, 'existing-42');
      expect(controller.canSend, isFalse);

      await waitUntil(() => !controller.isOpening.value);
      expect(controller.error.value, isA<RouterException>());
      expect(controller.canSend, isFalse);

      // Retrying once the router recovers succeeds and enables sending.
      router.failGet = false;
      await controller.retryOpen();

      expect(controller.error.value, isNull);
      expect(controller.session?.id, 'existing-42');
      expect(controller.isConnected.value, isTrue);
      expect(controller.canSend, isTrue);
      expect(router.createdBodies, isEmpty);
      expect(router.arrived, contains('GET /v1/agents/sessions/existing-42'));

      await controller.close();
      controller.dispose();
    });

    test(
      'unreadable photo restores draft to composer, reports error, and avoids retry-stuck state',
      () async {
        final controller = AISessionController(agents: agents, lazy: false);
        await controller.open();

        final badFile = XFile.fromData(
          Uint8List.fromList([1, 2, 3]),
          name: 'notes.pdf',
          path: 'notes.pdf',
        );
        await controller.send('Please read this', attachments: [badFile]);
        await pumpEventQueue();

        expect(controller.error.value, isA<ConfigurationException>());
        expect(controller.error.value!.message, contains('notes.pdf'));
        // Draft text restored without the unreadable photo.
        expect(controller.composer.text, 'Please read this');
        expect(controller.composer.attachments, isEmpty);
        // Conversation is not stuck in error/retry state.
        expect(controller.conversation.status, AIConversationStatus.ready);
        expect(router.asked, isEmpty);

        await controller.close();
        controller.dispose();
      },
    );

    test('sendUIAction opens lazy session, marks used, and sends ui_action payload', () async {
      final controller = AISessionController(agents: agents, lazy: true);
      const action = AIUIAction(
        messageId: 'm1',
        format: AIUIFormat.openUI,
        name: 'pick_seat',
        label: 'Pick seat A1',
        payload: {'seat': 'A1'},
      );

      await controller.sendUIAction(action);

      expect(controller.activeSessionId.value, 's1');
      expect(router.asked.single['text'], 'Pick seat A1');
      expect(router.asked.single['ui_action'], action.toJson());

      await controller.close();
      controller.dispose();
      expect(router.deletedIds, isEmpty);
    });

    test('tracks isReconnecting when socket drops and pendingApprovals from session', () async {
      final tool = AgentTool(
        name: 'send_email',
        description: 'Send an email',
        approval: const ToolApproval(title: 'Send email?'),
        run: (_) async => 'sent',
      );
      final controller = AISessionController(
        agents: agents,
        options: SessionOptions(tools: [tool]),
      );
      await controller.open();

      // Tool approval arrives on socket.
      router.latestSocket.send({
        'type': 'tool_call',
        'id': 'call-1',
        'name': 'send_email',
        'arguments': '{}',
        'run': true,
      });
      await waitUntil(() => controller.pendingApprovals.value.length == 1);
      expect(controller.pendingApprovals.value.single.id, 'call-1');

      // Dropping the socket while router refuses reconnect temporarily enters reconnecting state.
      router.socketGate = Completer<void>();
      await router.latestSocket.drop();
      await waitUntil(() => !controller.isConnected.value);
      expect(controller.isReconnecting.value, isTrue);

      // Reconnecting clears isReconnecting.
      router.socketGate!.complete();
      await waitUntil(() => controller.isConnected.value);
      expect(controller.isReconnecting.value, isFalse);

      await controller.close();
      controller.dispose();
    });

    test(
      'voice property hands off from chat to voice and leaves chat open on voice.leave',
      () async {
        final controller = AISessionController(agents: agents, lazy: true);

        // Starting voice opens the lazy chat session, marks it used, and calls startVoice.
        await controller.voice.start();

        expect(controller.session, isNotNull);
        expect(controller.activeSessionId.value, 's1');
        expect(router.voiceStartedIds, ['s1']);
        expect(controller.isConnected.value, isTrue);

        // Leaving voice calls stopVoice while keeping the chat session open and connected.
        await controller.voice.leave();
        expect(router.voiceStoppedIds, ['s1']);
        expect(controller.isConnected.value, isTrue);

        await controller.close();
        controller.dispose();
        // Used via voice, so never deleted as empty chat.
        expect(router.deletedIds, isEmpty);
      },
    );
  });
}
