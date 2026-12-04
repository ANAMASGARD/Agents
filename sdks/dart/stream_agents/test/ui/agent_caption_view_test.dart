// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents_core/stream_agents_core.dart';
import 'package:stream_agents/src/rtc/rtc.dart';
import 'package:stream_agents/src/state/state.dart';
import 'package:stream_agents/src/ui/ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AgentCaptionView', () {
    testWidgets('renders SizedBox.shrink when caption is null or empty', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AgentCaptionView(caption: null))),
      );
      expect(find.byType(AnimatedOpacity), findsNothing);
      expect(find.byType(Text), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AgentCaptionView(caption: VoiceCaption(text: '   ', isUser: false)),
          ),
        ),
      );
      expect(find.byType(AnimatedOpacity), findsNothing);
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('shows speaker label, user italics, and respects visibility flag', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AgentCaptionView(
              caption: VoiceCaption(text: 'Order A-1042 arrives today.', isUser: false),
            ),
          ),
        ),
      );

      expect(find.text('Agent'), findsOneWidget);
      expect(find.text('Order A-1042 arrives today.'), findsOneWidget);
      final opacityVisible = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
      expect(opacityVisible.opacity, 1.0);

      // User caption renders italic text and user speaker label; hidden fades opacity to 0.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AgentCaptionView(
              caption: VoiceCaption(text: 'Thanks a lot!', isUser: true, isVisible: false),
              userLabel: 'Ada',
            ),
          ),
        ),
      );

      expect(find.text('Ada'), findsOneWidget);
      final userText = tester.widget<Text>(find.text('Thanks a lot!'));
      expect(userText.style?.fontStyle, FontStyle.italic);
      final opacityHidden = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
      expect(opacityHidden.opacity, 0.0);
    });

    testWidgets('hides speaker label when showSpeaker is false', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AgentCaptionView(
              caption: VoiceCaption(text: 'Hello there', isUser: false),
              showSpeaker: false,
            ),
          ),
        ),
      );

      expect(find.text('Agent'), findsNothing);
      expect(find.text('Hello there'), findsOneWidget);
    });

    testWidgets('tail-fits long captions to maxLines so newest words stay visible', (tester) async {
      const longCaption =
          'alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                child: AgentCaptionView(
                  caption: VoiceCaption(text: longCaption, isUser: false),
                  showSpeaker: false,
                  padding: EdgeInsets.zero,
                  textStyle: TextStyle(fontSize: 16, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      );

      final rendered = tester.widget<Text>(find.byType(Text)).data!;
      expect(rendered, startsWith('…'));
      expect(rendered, endsWith('november'));
      expect(rendered.length, lessThan(longCaption.length));
    });

    test(
      'fitTail returns original text when it fits and ellipses leading words when overflowing',
      () {
        const style = TextStyle(fontSize: 16);
        expect(AgentCaptionView.fitTail('short text', style: style, maxWidth: 400), 'short text');

        const longText =
            'one two three four five six seven eight nine ten eleven twelve thirteen fourteen';
        final fitted = AgentCaptionView.fitTail(longText, style: style, maxWidth: 160, maxLines: 2);
        expect(fitted, startsWith('…'));
        expect(fitted, endsWith('fourteen'));
        expect(fitted.length, lessThan(longText.length));
      },
    );

    testWidgets('AgentCaptionView.controller binds to AIVoiceController', (tester) async {
      final agents = StreamAgents(url: Uri.parse('http://127.0.0.1:1'), customerId: 'acme');
      final voice = AIVoiceController.standalone(agents: agents);

      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AgentCaptionView.controller(voice))),
      );
      expect(find.byType(Text), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      voice.dispose();
      agents.close();
    });
  });
}
