import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents/src/core/core.dart';
import 'package:stream_agents/src/state/state.dart';
import 'package:stream_agents/src/ui/ui.dart';
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';

import 'support/fake_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('AgentVoiceView', () {
    testWidgets(
      'renders orb and wave visualizers in plain MaterialApp and handles default controls',
      (tester) async {
        final agents = StreamAgents(url: Uri.parse('http://127.0.0.1:1'), customerId: 'acme');
        final voice = AIVoiceController.standalone(agents: agents);
        var closed = false;

        // Orb style renders AIVoiceGlowView.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AgentVoiceView(
                voice: voice,
                style: AgentVoiceStyle.orb,
                onClose: () => closed = true,
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(AIVoiceGlowView), findsOneWidget);
        expect(find.byType(AIVoiceWaveView), findsNothing);
        expect(find.byTooltip('Mute'), findsOneWidget);
        expect(find.byTooltip('Turn camera on'), findsOneWidget);
        expect(find.byTooltip('End call'), findsOneWidget);

        // Tap mute -> toggles voice.isMuted and tooltip becomes Unmute.
        await tester.tap(find.byTooltip('Mute'));
        await tester.pump();
        expect(voice.isMuted.value, isTrue);
        expect(find.byTooltip('Unmute'), findsOneWidget);

        // Tap end call -> invokes onClose.
        await tester.tap(find.byTooltip('End call'));
        await tester.pump();
        expect(closed, isTrue);

        // Switch to wave style -> renders AIVoiceWaveView.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AgentVoiceView(voice: voice, style: AgentVoiceStyle.wave),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(AIVoiceWaveView), findsOneWidget);
        expect(find.byType(AIVoiceGlowView), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        voice.dispose();
        agents.close();
      },
    );

    testWidgets('supports slot overrides for visualizer, caption, controls, camera, and error', (
      tester,
    ) async {
      late UiTestRouter router;
      late StreamAgents agents;
      late AIVoiceController voice;

      await tester.runAsync(() async {
        router = await UiTestRouter.start()
          ..failCreate = true;
        agents = StreamAgents(url: router.url, customerId: 'acme')
          ..setUser(const StreamUser(id: 'ada'), token: () async => 'token');
        voice = AIVoiceController.standalone(agents: agents);
        await voice.start();
      });

      var retryCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AgentVoiceView(
              voice: voice,
              visualizerBuilder: (_, snapshot) => Text('Viz:${snapshot.agentState.name}'),
              captionBuilder: (_, caption) => Text('Cap:${caption?.text ?? 'empty'}'),
              controlsBuilder: (_, snapshot) => Text('Controls:muted=${snapshot.isMuted}'),
              cameraPreviewBuilder: (_, snapshot) =>
                  Text('Cam:enabled=${snapshot.isCameraEnabled}'),
              errorBuilder: (_, error, retry) => TextButton(
                onPressed: () {
                  retryCount++;
                  retry();
                },
                child: Text('Err:${error.message}'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Viz:idle'), findsOneWidget);
      expect(find.text('Cap:empty'), findsOneWidget);
      expect(find.text('Controls:muted=false'), findsOneWidget);
      expect(find.text('Cam:enabled=false'), findsOneWidget);
      expect(find.textContaining('Err:'), findsOneWidget);
      expect(find.byType(AIVoiceGlowView), findsNothing);

      await tester.tap(find.textContaining('Err:'));
      await tester.pump();
      expect(retryCount, 1);
      await tester.runAsync(() => waitUntil(() => !voice.isStarting.value));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await voice.leave();
        voice.dispose();
        agents.close();
        await router.close();
      });
    });
  });

  group('AgentCameraPreview', () {
    testWidgets('renders placeholder (or SizedBox.shrink) when camera is off or not joined', (
      tester,
    ) async {
      final agents = StreamAgents(url: Uri.parse('http://127.0.0.1:1'), customerId: 'acme');
      final voice = AIVoiceController.standalone(agents: agents);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AgentCameraPreview(
              voice: voice,
              placeholder: const Text('Camera Off Placeholder'),
            ),
          ),
        ),
      );
      expect(find.text('Camera Off Placeholder'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AgentCameraPreview(voice: voice)),
        ),
      );
      expect(find.text('Camera Off Placeholder'), findsNothing);
      expect(find.byType(ClipRRect), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      voice.dispose();
      agents.close();
    });
  });
}
