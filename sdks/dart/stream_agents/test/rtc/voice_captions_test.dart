import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents/stream_agents.dart';

Turn _agentTurn(String id, String text) =>
    Turn(id: id, speaker: Speaker.agent, text: text, at: DateTime(2026));

Turn _userTurn(String id, String text) =>
    Turn(id: id, speaker: const ParticipantSpeaker(), text: text, at: DateTime(2026));

void main() {
  group('VoiceCaption', () {
    test('supports value equality, hashCode, and toString', () {
      const a = VoiceCaption(text: 'Hello', isUser: true);
      const b = VoiceCaption(text: 'Hello', isUser: true, isVisible: true);
      const c = VoiceCaption(text: 'Hello', isUser: true, isVisible: false);

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), contains('Hello'));
      expect(a.toString(), contains('isUser: true'));
      expect(c.toString(), contains('isVisible: false'));
    });
  });

  group('VoiceCaptionTracker.sentence', () {
    test('holds back partial words until a whole word is revealed', () {
      expect(VoiceCaptionTracker.sentence('Hello world', 0), '');
      expect(VoiceCaptionTracker.sentence('Hello world', 3), '');
      expect(VoiceCaptionTracker.sentence('Hello world', 6), 'Hello');
      expect(VoiceCaptionTracker.sentence('Hello world', 10), 'Hello');
      expect(VoiceCaptionTracker.sentence('Hello world', 11), 'Hello world');
    });

    test('returns only the current sentence after sentence-ending punctuation or newlines', () {
      const text = 'First sentence. Second! Third?\nFourth line';
      expect(VoiceCaptionTracker.sentence(text, text.length), 'Fourth line');
      expect(VoiceCaptionTracker.sentence('First sentence. Second word', 23), 'Second');
    });

    test('clamps out-of-range counts safely', () {
      expect(VoiceCaptionTracker.sentence('Hi', -5), '');
      expect(VoiceCaptionTracker.sentence('Hi', 99), 'Hi');
    });
  });

  group('VoiceCaptionTracker', () {
    test('reveals agent words at 15 chars/sec while audible and pauses during silence', () {
      var now = Duration.zero;
      final tracker = VoiceCaptionTracker(elapsed: () => now);
      final turn = _agentTurn('t1', 'Hello there friend');

      // 0ms: nothing spoken yet.
      expect(tracker.update(turn: turn, agentIsAudible: true, agentIsAnswering: true), isNull);

      // 400ms audible -> 6 chars ('Hello ') -> whole word 'Hello'.
      now = const Duration(milliseconds: 400);
      expect(
        tracker.update(turn: turn, agentIsAudible: true, agentIsAnswering: true),
        const VoiceCaption(text: 'Hello', isUser: false, isVisible: true),
      );

      // 600ms silent -> pacing pauses, still 'Hello'.
      now = const Duration(milliseconds: 1000);
      expect(
        tracker.update(turn: turn, agentIsAudible: false, agentIsAnswering: true),
        const VoiceCaption(text: 'Hello', isUser: false, isVisible: true),
      );

      // Another 400ms audible (total 800ms spoken -> 12 chars -> 'Hello there ').
      now = const Duration(milliseconds: 1400);
      expect(
        tracker.update(turn: turn, agentIsAudible: true, agentIsAnswering: true),
        const VoiceCaption(text: 'Hello there', isUser: false, isVisible: true),
      );
    });

    test('flushes remaining agent text once silent past finished (1500ms) and not answering', () {
      var now = Duration.zero;
      final tracker = VoiceCaptionTracker(elapsed: () => now);
      final turn = _agentTurn('t1', 'Hello there friend');

      // 400ms audible -> reveals 'Hello'.
      now = const Duration(milliseconds: 400);
      expect(
        tracker.update(turn: turn, agentIsAudible: true, agentIsAnswering: false),
        const VoiceCaption(text: 'Hello', isUser: false, isVisible: true),
      );

      // At 1900ms (exactly 1500ms silent): not strictly > 1500ms yet.
      now = const Duration(milliseconds: 1900);
      expect(
        tracker.update(turn: turn, agentIsAudible: false, agentIsAnswering: false),
        const VoiceCaption(text: 'Hello', isUser: false, isVisible: true),
      );

      // At 1901ms (> 1500ms silent and not answering): flushes full turn text.
      now = const Duration(milliseconds: 1901);
      expect(
        tracker.update(turn: turn, agentIsAudible: false, agentIsAnswering: false),
        const VoiceCaption(text: 'Hello there friend', isUser: false, isVisible: true),
      );
    });

    test('shows user turn immediately and hides it after 2500ms linger', () {
      var now = Duration.zero;
      final tracker = VoiceCaptionTracker(elapsed: () => now);
      final turn = _userTurn('u1', 'How is the weather?');

      expect(
        tracker.update(turn: turn, agentIsAudible: false, agentIsAnswering: false),
        const VoiceCaption(text: 'How is the weather?', isUser: true, isVisible: true),
      );
      expect(tracker.isVisible, isTrue);

      now = const Duration(milliseconds: 2499);
      expect(
        tracker.update(turn: turn, agentIsAudible: false, agentIsAnswering: false),
        const VoiceCaption(text: 'How is the weather?', isUser: true, isVisible: true),
      );

      now = const Duration(milliseconds: 2500);
      expect(
        tracker.update(turn: turn, agentIsAudible: false, agentIsAnswering: false),
        const VoiceCaption(text: 'How is the weather?', isUser: true, isVisible: false),
      );
      expect(tracker.isVisible, isFalse);

      // Subsequent ticks keep isVisible false without flickering back to true.
      now = const Duration(milliseconds: 2600);
      expect(
        tracker.update(turn: turn, agentIsAudible: false, agentIsAnswering: false),
        const VoiceCaption(text: 'How is the weather?', isUser: true, isVisible: false),
      );
    });

    test('resets pacing when a new agent turn begins', () {
      var now = Duration.zero;
      final tracker = VoiceCaptionTracker(elapsed: () => now);

      now = const Duration(seconds: 2);
      tracker.update(
        turn: _agentTurn('t1', 'First reply here.'),
        agentIsAudible: true,
        agentIsAnswering: false,
      );

      // Switch to a new turn while silent: pacing starts at 0 so previous caption lingers.
      now = const Duration(milliseconds: 2100);
      final caption = tracker.update(
        turn: _agentTurn('t2', 'Second reply'),
        agentIsAudible: false,
        agentIsAnswering: true,
      );
      expect(caption?.text, 'First reply here.');

      // Once audible on the new turn for 500ms (7 chars -> 'Second '), new turn reveals.
      now = const Duration(milliseconds: 2600);
      expect(
        tracker.update(
          turn: _agentTurn('t2', 'Second reply'),
          agentIsAudible: true,
          agentIsAnswering: true,
        ),
        const VoiceCaption(text: 'Second', isUser: false, isVisible: true),
      );
    });

    test('reset clears current caption and visibility', () {
      var now = Duration.zero;
      final tracker = VoiceCaptionTracker(elapsed: () => now);
      tracker.update(
        turn: _userTurn('u1', 'Hello'),
        agentIsAudible: false,
        agentIsAnswering: false,
      );
      expect(tracker.current, isNotNull);

      tracker.reset();

      expect(tracker.current, isNull);
      expect(tracker.isVisible, isFalse);
    });
  });
}
