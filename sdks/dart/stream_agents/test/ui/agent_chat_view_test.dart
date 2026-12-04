import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents/src/core/core.dart';
import 'package:stream_agents/src/state/state.dart';
import 'package:stream_agents/src/ui/ui.dart';

import 'support/fake_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('AgentChatView', () {
    testWidgets(
      'renders in plain MaterialApp with empty state, starters, header/footer slots, and voice button',
      (tester) async {
        late UiTestRouter router;
        late StreamAgents agents;
        late AISessionController controller;

        await tester.runAsync(() async {
          router = await UiTestRouter.start();
          agents = StreamAgents(url: router.url, customerId: 'acme')
            ..setUser(const StreamUser(id: 'ada'), token: () async => 'token');
          controller = AISessionController(agents: agents, lazy: false);
          await controller.open();
        });

        var voiceTapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AgentChatView(
                controller: controller,
                starters: const ['Check order A-1042', 'Return an item'],
                emptyBuilder: (_) => const Text('Welcome to Support'),
                headerBuilder: (_, snapshot) => Text('Header:${snapshot.messages.length}'),
                footerBuilder: (_, snapshot) => Text('Footer:${snapshot.status}'),
                onVoicePressed: () => voiceTapped = true,
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Header:0'), findsOneWidget);
        expect(find.text('Welcome to Support'), findsOneWidget);
        expect(find.text('Footer:ready'), findsOneWidget);
        expect(find.text('Check order A-1042'), findsOneWidget);
        expect(find.text('Return an item'), findsOneWidget);

        // Tap voice button.
        await tester.tap(find.byTooltip('Start voice'));
        await tester.pump();
        expect(voiceTapped, isTrue);

        // Tap a starter chip -> sends message and receives reply.
        await tester.tap(find.text('Check order A-1042'));
        await tester.pump();
        await tester.runAsync(() async {
          await waitUntil(() => router.asked.isNotEmpty);
          router.latestSocket
            ..send({'type': 'responding', 'turn_id': 't-1'})
            ..send({'type': 'responded', 'turn_id': 't-1', 'text': 'Order A-1042 arrives Friday.'});
          await waitUntil(
            () => controller.conversation.messages.any(
              (m) => m.text == 'Order A-1042 arrives Friday.',
            ),
          );
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(router.asked.single['text'], 'Check order A-1042');
        expect(find.text('Order A-1042 arrives Friday.'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await controller.close();
          controller.dispose();
          agents.close();
          await router.close();
        });
      },
    );

    testWidgets('shows errorBuilder and retries open when session open fails', (tester) async {
      late UiTestRouter router;
      late StreamAgents agents;
      late AISessionController controller;

      await tester.runAsync(() async {
        router = await UiTestRouter.start()
          ..failGet = true;
        agents = StreamAgents(url: router.url, customerId: 'acme')
          ..setUser(const StreamUser(id: 'ada'), token: () async => 'token');
        controller = AISessionController(agents: agents, sessionId: 'existing-1');
        await waitUntil(() => controller.error.value != null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AgentChatView(
              controller: controller,
              errorBuilder: (_, error, retry) => Row(
                children: [
                  Text('CustomError:${error.message}'),
                  TextButton(onPressed: retry, child: const Text('RetryNow')),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('CustomError:'), findsOneWidget);
      expect(find.text('RetryNow'), findsOneWidget);

      // Allow router to succeed and tap RetryNow.
      router.failGet = false;
      await tester.tap(find.text('RetryNow'));
      await tester.pump();
      await tester.runAsync(() async {
        await waitUntil(() => controller.isConnected.value && controller.error.value == null);
      });
      await tester.pump();

      expect(find.textContaining('CustomError:'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await controller.close();
        controller.dispose();
        agents.close();
        await router.close();
      });
    });

    testWidgets('shows reconnectingBuilder when session socket drops and hides when restored', (
      tester,
    ) async {
      late UiTestRouter router;
      late StreamAgents agents;
      late AISessionController controller;

      await tester.runAsync(() async {
        router = await UiTestRouter.start();
        agents = StreamAgents(url: router.url, customerId: 'acme')
          ..setUser(const StreamUser(id: 'ada'), token: () async => 'token');
        controller = AISessionController(agents: agents, lazy: false);
        await controller.open();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AgentChatView(
              controller: controller,
              reconnectingBuilder: (_, _) => const Text('ReconnectingCustom'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('ReconnectingCustom'), findsNothing);

      // Hold reconnect behind a gate and drop socket so controller enters reconnecting state.
      final gate = router.socketGate = Completer<void>();
      await tester.runAsync(() async {
        await router.latestSocket.drop();
        await waitUntil(() => controller.isReconnecting.value);
      });
      await tester.pump();

      expect(find.text('ReconnectingCustom'), findsOneWidget);

      // Release gate and wait for reconnection.
      gate.complete();
      await tester.runAsync(() async {
        await waitUntil(() => controller.isConnected.value && !controller.isReconnecting.value);
      });
      await tester.pump();
      expect(find.text('ReconnectingCustom'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await controller.close();
        controller.dispose();
        agents.close();
        await router.close();
      });
    });
  });
}
