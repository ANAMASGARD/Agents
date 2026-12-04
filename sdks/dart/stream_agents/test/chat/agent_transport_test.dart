import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stream_chat/stream_chat.dart' as stream;
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';
import 'package:stream_agents/src/chat/chat.dart';
import 'package:stream_agents/src/chat/photos.dart';
import 'package:stream_agents_core/stream_agents_core.dart';

import 'support/router.dart';

void main() {
  group('AgentTransport', () {
    late TestRouter router;
    late StreamAgents agents;
    late stream.StreamChatClient client;
    late AgentSession session;

    setUp(() async {
      router = await TestRouter.start();
      agents = StreamAgents(url: router.url, customerId: 'acme')
        ..setUser(const StreamUser(id: 'ada'), token: () async => 'token');
      client = stream.StreamChatClient('stream-key', baseURL: router.url.toString());
      session = await agents.sessions.attach('s1');
    });

    tearDown(() async {
      await session.close();
      await client.dispose();
      agents.close();
      await router.close();
    });

    stream.Channel channelOf([List<stream.Message> messages = const []]) {
      final channel = client.channel('messaging', id: 'agent-s1');
      channel.state = stream.ChannelClientState(
        channel,
        stream.ChannelState(
          channel: stream.ChannelModel(type: 'messaging', id: 'agent-s1'),
          messages: messages,
        ),
      );
      return channel;
    }

    void receive(stream.Channel channel, stream.Message message) => client.handleEvent(
      stream.Event(type: stream.EventType.messageNew, cid: channel.cid, message: message),
    );

    void update(String cid, stream.Message message) => client.handleEvent(
      stream.Event(type: stream.EventType.messageUpdated, cid: cid, message: message),
    );

    AIConversation<AgentMessage> conversationOf(AgentTransport transport) {
      final conversation = AIConversation(transport: transport);
      addTearDown(conversation.dispose);
      return conversation;
    }

    AIConversation<AgentMessage> keptConversation([List<stream.Message> messages = const []]) =>
        conversationOf(AgentTransport(session, channelOf(messages)));

    group('shows', () {
      test("the channel's messages, but those deleted", () {
        final conversation = keptConversation([
          _question('q1'),
          stream.Message(id: 'gone', text: 'Deleted', deletedAt: DateTime.utc(2026)),
          _reply('m1', text: 'It ships on Friday.'),
        ]);

        expect([for (final m in conversation.messages) m.id], ['q1', 'm1']);
      });

      test('a message the channel receives', () async {
        final channel = channelOf([_question('q1')]);
        final conversation = conversationOf(AgentTransport(session, channel));

        receive(channel, _reply('m1', text: 'It ships on Friday.'));

        await until(() => conversation.messages.length == 2);
      });

      test("a reply's thinking whole, from its live updates", () async {
        final channel = channelOf([
          _reply('m1', generating: true, attachments: [_thinking]),
        ]);
        final conversation = conversationOf(AgentTransport(session, channel));

        for (final (offset, text) in [(0, 'Checking '), (9, 'the refund policy.')]) {
          update(
            channel.cid!,
            _reply('m1', generating: true, attachments: [_thinking], reasoning: (offset, text)),
          );
        }

        await until(() {
          final reply = conversation.messages.last;
          return reply.reasoningText(reply.parts.single.reasoning!) ==
              'Checking the refund policy.';
        });
      });

      test("nothing new for another channel's live update", () async {
        final channel = channelOf([
          _reply('m1', generating: true, attachments: [_thinking]),
        ]);
        final conversation = conversationOf(AgentTransport(session, channel));
        final before = conversation.messages.single;

        update('messaging:elsewhere', _reply('m1', generating: true, reasoning: (0, 'Forged.')));
        // Only an update that never arrives proves this: wait as long as one takes to arrive.
        await pumpEventQueue();

        expect(conversation.messages.single, before);
      });

      test('the UI the socket streams over a reply being written', () async {
        final conversation = keptConversation([
          _reply(
            'm1',
            generating: true,
            extraData: {
              'support_runtime': {'turn_id': 't1'},
            },
          ),
        ]);
        final socket = await router.socket;

        socket
          ..send('{"type":"responding","turn_id":"t1"}')
          ..send(
            '{"type":"ui_delta","turn_id":"t1","format":"openui","version":"1",'
            r'"delta":"root = Card()\n"}',
          );

        await until(() => '${conversation.messages.single.uiDocument?.content}'.contains('Card()'));
      });

      test('a message that did not change as it was, when another arrives', () async {
        final channel = channelOf([_question('q1')]);
        final conversation = conversationOf(AgentTransport(session, channel));
        final before = conversation.messages.single;

        receive(channel, _reply('m1', text: 'It ships on Friday.'));
        await until(() => conversation.messages.length == 2);

        expect(conversation.messages.first, same(before));
      });

      test("an incognito session's turns", () async {
        final conversation = conversationOf(AgentTransport(session, null));
        final socket = await router.socket;

        socket
          ..send('{"type":"responding","turn_id":"t1"}')
          ..send(
            '{"pending_work":false,"type":"responded","turn_id":"t1",'
            '"text":"It ships on Friday.","time_to_first_token_ms":90}',
          );

        await until(() => conversation.messages.lastOrNull?.text == 'It ships on Friday.');
      });

      test('coalesces simultaneous messagesStream and messageUpdated into one publish', () async {
        final channel = channelOf([
          _reply('m1', generating: true, attachments: [_thinking]),
        ]);
        final conversation = conversationOf(AgentTransport(session, channel));
        await pumpEventQueue();

        var notifications = 0;
        conversation.addListener(() => notifications++);

        update(
          channel.cid!,
          _reply(
            'm1',
            text: 'Checking now.',
            generating: true,
            attachments: [_thinking],
            reasoning: (0, 'Checking the policy.'),
          ),
        );
        await pumpEventQueue();

        expect(notifications, 1);
        final reply = conversation.messages.single;
        expect(reply.text, 'Checking now.');
        expect(reply.reasoningText(reply.parts.single.reasoning!), 'Checking the policy.');
      });

      test('invalidates cached reply when live reasoning grows on the same message', () async {
        final initial = _reply('m1', generating: true, attachments: [_thinking]);
        final channel = channelOf([initial]);
        final conversation = conversationOf(AgentTransport(session, channel));
        await pumpEventQueue();

        final before = conversation.messages.single;
        update(
          channel.cid!,
          _reply(
            'm1',
            generating: true,
            attachments: [_thinking],
            reasoning: (0, 'First thought.'),
          ),
        );
        await pumpEventQueue();
        final afterFirst = conversation.messages.single;
        expect(afterFirst, isNot(before));
        expect(afterFirst.reasoningText(afterFirst.parts.single.reasoning!), 'First thought.');

        // Even when the channel message itself keeps the same text, a new reasoning window
        // produces a distinct AgentMessage snapshot.
        update(
          channel.cid!,
          _reply(
            'm1',
            generating: true,
            attachments: [_thinking],
            reasoning: (14, ' Second thought.'),
          ),
        );
        await pumpEventQueue();
        final afterSecond = conversation.messages.single;
        expect(afterSecond, isNot(afterFirst));
        expect(
          afterSecond.reasoningText(afterSecond.parts.single.reasoning!),
          'First thought. Second thought.',
        );
      });

      test('memoizes unchanged incognito turns across streaming updates', () async {
        final conversation = conversationOf(AgentTransport(session, null));
        final socket = await router.socket;

        socket
          ..send('{"type":"responding","turn_id":"t1"}')
          ..send(
            '{"pending_work":false,"type":"responded","turn_id":"t1",'
            '"text":"First answer.","time_to_first_token_ms":50}',
          );
        await until(() => conversation.messages.lastOrNull?.text == 'First answer.');
        final firstTurn = conversation.messages.single;

        // Start a user turn and stream a second reply.
        await session.responses.create('Follow up');
        await until(() => conversation.messages.length == 2);
        final userTurn = conversation.messages.last;
        expect(conversation.messages.first, same(firstTurn));

        socket
          ..send('{"type":"responding","turn_id":"t2"}')
          ..send(
            '{"pending_work":false,"type":"responded","turn_id":"t2",'
            '"text":"Second answer.","time_to_first_token_ms":50}',
          );
        await until(() => conversation.messages.lastOrNull?.text == 'Second answer.');

        expect(conversation.messages[0], same(firstTurn));
        expect(conversation.messages[1], same(userTurn));
      });
    });

    group('says the agent is', () {
      test('thinking while it responds', () async {
        final conversation = keptConversation();

        (await router.socket).send('{"type":"responding","turn_id":"t1"}');

        await until(
          () =>
              conversation.activity == const AIAgentActivity(state: AIAgentActivityState.thinking),
        );
      });

      test('working on the skills it named', () async {
        final conversation = keptConversation();

        (await router.socket)
          ..send('{"type":"responding","turn_id":"t1"}')
          ..send('{"type":"delegated","skill":"refund_decision"}');

        await until(
          () =>
              conversation.activity ==
              const AIAgentActivity(
                state: AIAgentActivityState.checkingExternalSources,
                text: 'Working on refund decision',
              ),
        );
      });

      test('not answering once the model failed', () async {
        final conversation = keptConversation();

        (await router.socket).send('{"type":"error","context":"llm","error":"provider 500"}');

        await until(() => conversation.activity?.state == AIAgentActivityState.error);
      });

      test('not answering once the speech-to-speech model failed', () async {
        final conversation = keptConversation();

        (await router.socket).send('{"type":"error","context":"sts","error":"provider 500"}');

        await until(() => conversation.activity?.state == AIAgentActivityState.error);
      });

      test('answering still when something else failed', () async {
        final conversation = keptConversation();
        final socket = await router.socket;

        socket
          ..send('{"type":"responding","turn_id":"t1"}')
          ..send('{"type":"error","context":"stt","error":"provider 500"}');
        await until(() => conversation.activity != null);
        // Only an error activity that never arrives proves this: let the frames be read.
        await pumpEventQueue();

        expect(conversation.activity?.state, AIAgentActivityState.thinking);
      });

      test('not answering until its next reply starts', () async {
        final conversation = keptConversation();
        final socket = await router.socket;

        socket
          ..send('{"type":"error","context":"llm","error":"provider 500"}')
          ..send('{"type":"delegated","skill":"refund_decision"}');
        await until(() => conversation.activity?.state == AIAgentActivityState.error);
        // The state changed after the failure; it is still the failure that shows.
        await pumpEventQueue();
        expect(conversation.activity?.state, AIAgentActivityState.error);

        socket.send('{"type":"responding","turn_id":"t2"}');
        await until(() => conversation.activity?.state == AIAgentActivityState.thinking);
      });
    });

    group('asks', () {
      test("with the person's text", () async {
        final conversation = keptConversation();

        conversation.send('Where is order A-1042?');

        await until(() => router.asked.length == 1);
        expect(router.asked.single['text'], 'Where is order A-1042?');
      });

      test('with a photo, shrunk to 1280 pixels', () async {
        final transport = AgentTransport(session, channelOf());
        addTearDown(transport.disconnect);

        final [image] = await AgentTransport.images([_png(2560, 1440)]);

        final jpeg = img.decodeJpg(_bytesOf(image.url))!;
        expect((jpeg.width, jpeg.height), (1280, 720));
      });

      test('with a photo one pixel high, kept one pixel high', () async {
        final [image] = await AgentTransport.images([_png(3000, 1)]);

        final jpeg = img.decodeJpg(_bytesOf(image.url))!;
        expect((jpeg.width, jpeg.height), (1280, 1));
      });

      test('with a small photo as large as it is', () async {
        final [image] = await AgentTransport.images([_png(640, 480)]);

        final jpeg = img.decodeJpg(_bytesOf(image.url))!;
        expect((jpeg.width, jpeg.height), (640, 480));
      });

      test('nothing with a file that is not a photo', () async {
        final transport = AgentTransport(session, channelOf());
        addTearDown(transport.disconnect);

        await expectLater(
          transport.send(
            AIConversationRequest(
              kind: AIConversationRequestKind.message,
              text: 'Read this',
              attachments: [
                XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'notes.pdf'),
              ],
              messageId: 'q1',
            ),
          ),
          throwsA(isA<ConfigurationException>()),
        );
        expect(router.asked, isEmpty);
      });

      test('with options from requestBuilder', () async {
        final transport = AgentTransport(
          session,
          channelOf(),
          requestBuilder: (request) => AgentRequestOptions(
            maxOutputTokens: 256,
            reasoningEffort: 'high',
            uiAction: {'v': 1, 'name': 'choose', 'text_seen': request.text},
          ),
        );
        addTearDown(transport.disconnect);

        await transport.send(
          AIConversationRequest(
            kind: AIConversationRequestKind.message,
            text: 'Compare plans',
            messageId: 'q1',
          ),
        );

        expect(router.asked.single, {
          'text': 'Compare plans',
          'max_output_tokens': 256,
          'reasoning_effort': 'high',
          'ui_action': {'v': 1, 'name': 'choose', 'text_seen': 'Compare plans'},
          'request_id': isA<String>(),
        });
      });

      test('encodes multiple photos concurrently while preserving order', () async {
        final sizes = [(100, 50), (200, 100), (300, 150), (400, 200), (500, 250)];
        final images = await Photos.sources([for (final (w, h) in sizes) _png(w, h)]);

        expect([
          for (final image in images)
            () {
              final decoded = img.decodeJpg(_bytesOf(image.url))!;
              return (decoded.width, decoded.height);
            }(),
        ], sizes);
      });

      test('Photos.trySources reports per-file failures in original order', () async {
        final bad1 = XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'notes.pdf');
        final bad2 = XFile.fromData(Uint8List.fromList([4, 5, 6]), name: 'broken.bin');
        final result = await Photos.trySources([
          _png(120, 60),
          bad1,
          _png(240, 120),
          bad2,
          _png(360, 180),
        ]);

        expect(result.failed, [same(bad1), same(bad2)]);
        expect(
          [
            for (final image in result.images)
              () {
                final decoded = img.decodeJpg(_bytesOf(image.url))!;
                return (decoded.width, decoded.height);
              }(),
          ],
          [(120, 60), (240, 120), (360, 180)],
        );
        expect(await Photos.trySources(const []), (
          images: const <AgentImage>[],
          failed: const <XFile>[],
        ));
      });
    });

    group('rate', () {
      test('delegates reply ratings to onRate', () async {
        final ratings = <(String, AIMessageRating?)>[];
        final channel = channelOf([_reply('m1', text: 'It ships on Friday.')]);
        final conversation = conversationOf(
          AgentTransport(
            session,
            channel,
            onRate: (reply, rating) async => ratings.add((reply.id, rating)),
          ),
        );
        final reply = conversation.messages.single;

        conversation.rate(reply, AIMessageRating.positive);
        await until(() => ratings.length == 1);

        conversation.rate(reply, null);
        await until(() => ratings.length == 2);

        expect(ratings, [('m1', AIMessageRating.positive), ('m1', null)]);
      });

      test('is a no-op when onRate is omitted', () async {
        final transport = AgentTransport(session, channelOf([_reply('m1')]));
        addTearDown(transport.disconnect);
        final reply = AgentMessage.fromMessage(_reply('m1'), LiveReasoning());

        await transport.rate(reply, AIMessageRating.negative);
      });
    });

    group('sendUIAction', () {
      const action = AIUIAction(
        messageId: 'm1',
        format: AIUIFormat.openUI,
        name: 'select_option',
        label: 'Reserve table T2',
        payload: {'table': 'T2'},
      );

      test('sends immediately when no reply is generating', () async {
        final transport = AgentTransport(session, channelOf([_reply('m1', text: 'Pick a table.')]));
        addTearDown(transport.disconnect);

        await transport.sendUIAction(action);

        expect(router.asked.single['text'], 'Reserve table T2');
        expect(router.asked.single['ui_action'], action.toJson());
      });

      test('waits until a generating channel reply finishes before sending', () async {
        final channel = channelOf([_reply('m1', generating: true)]);
        final transport = AgentTransport(session, channel);
        addTearDown(transport.disconnect);

        final sending = transport.sendUIAction(action);
        await pumpEventQueue();
        expect(router.asked, isEmpty);

        update(channel.cid!, _reply('m1', text: 'Pick a table.', generating: false));
        await sending;

        expect(router.asked.single['text'], 'Reserve table T2');
        expect(router.asked.single['ui_action'], action.toJson());
      });

      test('waits until a generating incognito turn finishes before sending', () async {
        final transport = AgentTransport(session, null);
        addTearDown(transport.disconnect);
        final socket = await router.socket;

        socket.send('{"type":"responding","turn_id":"t1"}');
        await until(() => session.turnMessages.any((turn) => turn.isGenerating));

        final sending = transport.sendUIAction(action);
        await pumpEventQueue();
        expect(router.asked, isEmpty);

        socket.send(
          '{"pending_work":false,"type":"responded","turn_id":"t1",'
          '"text":"Pick a table.","time_to_first_token_ms":50}',
        );
        await sending;

        expect(router.asked.single['text'], 'Reserve table T2');
        expect(router.asked.single['ui_action'], action.toJson());
      });

      test('completes cleanly without sending if disconnected while waiting', () async {
        final channel = channelOf([_reply('m1', generating: true)]);
        final transport = AgentTransport(session, channel);

        final sending = transport.sendUIAction(action);
        await pumpEventQueue();
        expect(router.asked, isEmpty);

        transport.disconnect();
        await sending;

        expect(router.asked, isEmpty);
      });
    });

    group('loads older messages', () {
      final older = [for (var i = 0; i < 30; i++) 'old$i'];

      setUp(
        () => client.connectUser(
          stream.User(id: 'ada'),
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoiYWRhIn0.c2ln',
          connectWebSocket: false,
        ),
      );

      test('before the oldest one loaded', () async {
        router.page = older;
        final conversation = conversationOf(
          AgentTransport(session, channelOf([_question('q1')]), hasOlderMessages: true),
        );

        await conversation.loadOlderMessages();

        final pagination = router.queried.single['messages']! as Map<String, Object?>;
        expect((pagination['id_lt'], pagination['limit']), ('q1', 30));
        expect([for (final m in conversation.messages) m.id], [...older, 'q1']);
      });

      test('and says there are more after a full page', () async {
        router.page = older;
        final conversation = conversationOf(
          AgentTransport(session, channelOf([_question('q1')]), hasOlderMessages: true),
        );

        await conversation.loadOlderMessages();

        expect(conversation.hasOlderMessages, isTrue);
      });

      test('and says there are none after a page one short', () async {
        router.page = older.sublist(1);
        final conversation = conversationOf(
          AgentTransport(session, channelOf([_question('q1')]), hasOlderMessages: true),
        );

        await conversation.loadOlderMessages();

        expect(conversation.hasOlderMessages, isFalse);
      });
    });

    test('send throws what asking failed with', () async {
      router.refuseAsking = true;
      final transport = AgentTransport(session, channelOf());
      addTearDown(transport.disconnect);

      await expectLater(
        transport.send(
          AIConversationRequest(
            kind: AIConversationRequestKind.message,
            text: 'Where is order A-1042?',
            messageId: 'q1',
          ),
        ),
        throwsA(isA<RouterException>()),
      );
    });

    test('stop on a socket that is reconnecting throws', () async {
      final transport = AgentTransport(session, channelOf());
      addTearDown(transport.disconnect);

      await (await router.socket).close();
      await until(() => !session.isConnected.value);

      await expectLater(transport.stop(), throwsA(isA<SocketClosedException>()));
    });

    test('stop interrupts the reply', () async {
      final transport = AgentTransport(session, channelOf());
      addTearDown(transport.disconnect);

      await transport.stop();

      expect((await (await router.socket).next())['type'], 'interrupt');
    });

    group('decide', () {
      test("answers a call as the agent's own reply shows it", () async {
        final transport = AgentTransport(
          session,
          channelOf([
            _question('q1'),
            _reply(
              'm1',
              author: 'a1',
              attachments: [_waiting('call-issue')],
              extraData: {
                'support_runtime': {'command_id': 'cmd-1', 'turn_id': 't1'},
              },
            ),
          ]),
        );
        addTearDown(transport.disconnect);

        await transport.decide(_call('call-issue'), allowed: false);

        expect(await (await router.socket).next(), {
          'type': 'tool_approval',
          'tool_call_id': 'call-issue',
          'allowed': false,
          'request_id': 'cmd-1',
          'turn_id': 't1',
        });
      });

      test('reads no call from a reply somebody else wrote', () async {
        final transport = AgentTransport(
          session,
          channelOf([
            _reply('m1', author: 'mallory', attachments: [_waiting('call-issue')]),
          ]),
        );
        addTearDown(transport.disconnect);

        await expectLater(
          transport.decide(_call('call-issue'), allowed: true),
          throwsA(isA<ConfigurationException>()),
        );
      });

      test('refuses a call nothing shows waiting', () async {
        final transport = AgentTransport(session, channelOf());
        addTearDown(transport.disconnect);

        await expectLater(
          transport.decide(_call('call-1'), allowed: true),
          throwsA(isA<ConfigurationException>()),
        );
      });
    });

    group('approver', () {
      test('answers as the user setUser named', () {
        final transport = AgentTransport(session, channelOf());
        addTearDown(transport.disconnect);

        expect(transport.approver().identity.userId, 'ada');
      });

      test('offers no sign-in without signIn', () {
        final transport = AgentTransport(session, channelOf());
        addTearDown(transport.disconnect);

        expect(transport.approver().authorizer, isNull);
      });

      test('opens a sign-in at the URL the call waits on', () async {
        final transport = AgentTransport(session, channelOf());
        addTearDown(transport.disconnect);
        final opened = <String>[];

        final connected = await transport
            .approver(
              signIn: (url) async {
                opened.add(url);
                return true;
              },
            )
            .authorizer!
            .connect(_call('call-1'), Uri.parse('https://example.com/login'));

        expect(connected, isTrue);
        expect(opened, ['https://example.com/login']);
      });

      test('declines a sign-in on Not now', () async {
        final transport = AgentTransport(session, channelOf());
        addTearDown(transport.disconnect);

        await transport.approver(signIn: (_) async => true).authorizer!.decline(_call('call-1'));

        expect(await (await router.socket).next(), {
          'type': 'tool_approval',
          'tool_call_id': 'call-1',
          'allowed': false,
        });
      });
    });

    test('shows nothing more once disconnected', () async {
      final channel = channelOf([_question('q1')]);
      final transport = AgentTransport(session, channel);
      final conversation = conversationOf(transport);

      transport.disconnect();
      receive(channel, _reply('m1', text: 'It ships on Friday.'));
      // Only a message that never shows proves this: let the channel tell its listeners.
      await pumpEventQueue();

      expect([for (final m in conversation.messages) m.id], ['q1']);
    });

    test('lets go of the channel it set up once disconnected', () {
      final channel = channelOf([_question('q1')]);
      final transport = AgentTransport(session, channel, ownsChannel: true);

      transport.disconnect();

      expect(channel.state, isNull);
    });

    test("leaves a channel somebody else watched to them once disconnected", () {
      final channel = channelOf([_question('q1')]);
      final transport = AgentTransport(session, channel);

      transport.disconnect();

      expect(channel.state, isNotNull);
    });

    test('opens on a session opened without being followed', () async {
      final unwatched = await agents.agent('support').chat(const SessionOptions(watch: false));

      final transport = await AgentTransport.open(unwatched);
      addTearDown(transport.disconnect);

      expect(transport.session, same(unwatched));
    });

    test('aiConversation offers rating replies only', () async {
      final conversation = await aiConversation(session);
      addTearDown(conversation.dispose);

      expect(conversation.actions, AIConversationActions.rate);
    });

    test('aiConversation forwards a caller-supplied composer', () async {
      final composer = ChatComposerController();
      addTearDown(composer.dispose);
      final conversation = await aiConversation(session, composer: composer);
      addTearDown(conversation.dispose);

      expect(conversation.composer, same(composer));
    });

    test('SessionConversation.toAIConversation forwards options to aiConversation', () async {
      final composer = ChatComposerController();
      addTearDown(composer.dispose);
      final conversation = await session.toAIConversation(
        composer: composer,
        requestBuilder: (_) => const AgentRequestOptions(maxOutputTokens: 128),
      );
      addTearDown(conversation.dispose);

      expect(conversation.composer, same(composer));
      expect(conversation.actions, AIConversationActions.rate);

      conversation.send('Hello from extension');
      await until(() => router.asked.length == 1);
      expect(router.asked.single['text'], 'Hello from extension');
      expect(router.asked.single['max_output_tokens'], 128);
    });
  });
}

final _thinking = stream.Attachment(
  type: 'ai_reasoning',
  id: 'r1',
  extraData: const {'status': 'streaming', 'preview': 'Checking'},
);

stream.Message _question(String id) => stream.Message(id: id, text: 'Where is order A-1042?');

stream.Message _reply(
  String id, {
  String text = '',
  bool generating = false,
  String? author,
  List<stream.Attachment> attachments = const [],
  Map<String, Object?> extraData = const {},
  (int, String)? reasoning,
}) => stream.Message(
  id: id,
  text: text,
  user: author == null ? null : stream.User(id: author),
  attachments: attachments,
  extraData: {
    'ai_generated': true,
    'generating': generating,
    if (reasoning case (final offset, final text))
      'reasoning': {'id': 'r1', 'offset': offset, 'text': text},
    ...extraData,
  },
);

stream.Attachment _waiting(String id) => stream.Attachment.fromJson({
  'type': 'ai_tool_call',
  'id': id,
  'name': 'github_create_issue',
  'status': 'awaiting_approval',
  'executor': 'server',
  'approval': {'title': 'Open an issue?'},
});

AIToolCallPart _call(String id) =>
    AIToolCallPart(id: id, name: 'github_create_issue', status: AIToolCallStatus.awaitingApproval);

XFile _png(int width, int height) => XFile.fromData(
  img.encodePng(img.Image(width: width, height: height)),
  name: 'photo.png',
  mimeType: 'image/png',
);

Uint8List _bytesOf(String dataUri) => UriData.parse(dataUri).contentAsBytes();
