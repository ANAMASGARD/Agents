import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents/stream_agents.dart';

void main() {
  group('VoiceSpeaker', () {
    test('supports value equality, hashCode, and toString', () {
      const a = VoiceSpeaker(isUser: true, level: 0.75);
      const b = VoiceSpeaker(isUser: true, level: 0.75);
      const c = VoiceSpeaker(isUser: false, level: 0.75);

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), contains('isUser: true'));
      expect(a.toString(), contains('level: 0.75'));
    });
  });

  group('VoiceSpeakerTracker', () {
    test('returns null when nobody is speaking', () {
      var now = Duration.zero;
      final tracker = VoiceSpeakerTracker(elapsed: () => now);

      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: false, userLevel: 0),
        isNull,
      );
    });

    test('prioritizes agent audio over simultaneous local microphone audio', () {
      var now = const Duration(seconds: 1);
      final tracker = VoiceSpeakerTracker(elapsed: () => now);

      final speaker = tracker.update(
        agentIsSpeaking: true,
        agentLevel: 0.8,
        userIsSpeaking: true,
        userLevel: 0.6,
      );

      expect(speaker, const VoiceSpeaker(isUser: false, level: 0.8));
    });

    test('debounces user onset until user speaks for at least 120ms', () {
      var now = Duration.zero;
      final tracker = VoiceSpeakerTracker(elapsed: () => now);

      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.4),
        isNull,
      );

      now = const Duration(milliseconds: 119);
      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.5),
        isNull,
      );

      now = const Duration(milliseconds: 120);
      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.6),
        const VoiceSpeaker(isUser: true, level: 0.6),
      );
    });

    test('resets onset debounce when brief noise stops before 120ms', () {
      var now = Duration.zero;
      final tracker = VoiceSpeakerTracker(elapsed: () => now);

      tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.3);
      now = const Duration(milliseconds: 80);
      tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: false, userLevel: 0);

      now = const Duration(milliseconds: 100);
      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.4),
        isNull,
      );

      now = const Duration(milliseconds: 219);
      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.4),
        isNull,
      );

      now = const Duration(milliseconds: 220);
      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.4),
        const VoiceSpeaker(isUser: true, level: 0.4),
      );
    });

    test('suppresses local microphone echo for 300ms after agent stops speaking', () {
      var now = const Duration(milliseconds: 100);
      final tracker = VoiceSpeakerTracker(elapsed: () => now);

      // Agent speaking at 100ms, user mic also picking up audio.
      expect(
        tracker.update(
          agentIsSpeaking: true,
          agentLevel: 0.9,
          userIsSpeaking: true,
          userLevel: 0.5,
        ),
        const VoiceSpeaker(isUser: false, level: 0.9),
      );

      // Exactly 300ms later (at 400ms): still within echoTail (<= 300ms), suppressed.
      now = const Duration(milliseconds: 400);
      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.5),
        isNull,
      );

      // 301ms after agent stopped (at 401ms): past echoTail, user is now heard.
      now = const Duration(milliseconds: 401);
      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.5),
        const VoiceSpeaker(isUser: true, level: 0.5),
      );
    });

    test('reset clears echo-tail and onset history', () {
      var now = Duration.zero;
      final tracker = VoiceSpeakerTracker(elapsed: () => now);

      tracker.update(agentIsSpeaking: true, agentLevel: 0.9, userIsSpeaking: false, userLevel: 0);
      tracker.reset();

      now = const Duration(milliseconds: 10);
      tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.4);
      now = const Duration(milliseconds: 130);
      // Would have been within 300ms echo tail if reset had not cleared agentLastHeard.
      expect(
        tracker.update(agentIsSpeaking: false, agentLevel: 0, userIsSpeaking: true, userLevel: 0.4),
        const VoiceSpeaker(isUser: true, level: 0.4),
      );
    });
  });
}
