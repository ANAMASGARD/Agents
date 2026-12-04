import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents_core/stream_agents_core.dart';
import 'package:stream_agents/src/rtc/voice_presence.dart';
import 'package:stream_agents/src/rtc/voice_speaker.dart';
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';

void main() {
  group('describeAgentWork', () {
    test('formats a single skill with spaces instead of underscores', () {
      expect(describeAgentWork(['refund_decision']), 'Working on refund decision');
    });

    test('joins multiple skills with "and"', () {
      expect(
        describeAgentWork(['order_lookup', 'refund_decision']),
        'Working on order lookup and refund decision',
      );
    });

    test('falls back to Thinking when no skills are named', () {
      expect(describeAgentWork(const []), 'Thinking');
    });
  });

  group('VoicePresence', () {
    test('exposes audioLevel, isUserSpeaking, value equality, hashCode, and toString', () {
      const user = VoiceSpeaker(isUser: true, level: 0.65);
      const a = VoicePresence(
        agentState: AIVoiceAgentState.listening,
        statusLabel: 'Listening',
        speaker: user,
        activeSkills: ['search_docs'],
      );
      const b = VoicePresence(
        agentState: AIVoiceAgentState.listening,
        statusLabel: 'Listening',
        speaker: VoiceSpeaker(isUser: true, level: 0.65),
        activeSkills: ['search_docs'],
      );
      const c = VoicePresence(agentState: AIVoiceAgentState.idle, statusLabel: 'Ready');

      expect(a.audioLevel, 0.65);
      expect(a.isUserSpeaking, isTrue);
      expect(c.audioLevel, isNull);
      expect(c.isUserSpeaking, isFalse);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), contains('Listening'));
      expect(a.toString(), contains('search_docs'));
    });
  });

  group('computeVoicePresence', () {
    test('returns idle with empty status when call is over', () {
      expect(
        computeVoicePresence(over: true, joined: false, state: ConversationState.responding),
        const VoicePresence(agentState: AIVoiceAgentState.idle, statusLabel: ''),
      );
    });

    test('returns connecting before the call is joined', () {
      expect(
        computeVoicePresence(over: false, joined: false, state: ConversationState.idle),
        const VoicePresence(agentState: AIVoiceAgentState.connecting, statusLabel: 'Connecting'),
      );
    });

    test('returns speaking with audio level when agent is speaking', () {
      const speaker = VoiceSpeaker(isUser: false, level: 0.9);
      final presence = computeVoicePresence(
        over: false,
        joined: true,
        state: ConversationState.idle,
        speaker: speaker,
      );

      expect(presence.agentState, AIVoiceAgentState.speaking);
      expect(presence.statusLabel, 'Speaking');
      expect(presence.audioLevel, 0.9);
      expect(presence.isUserSpeaking, isFalse);
    });

    test('returns listening with audio level when user is speaking', () {
      const speaker = VoiceSpeaker(isUser: true, level: 0.45);
      final presence = computeVoicePresence(
        over: false,
        joined: true,
        state: const Working(['order_lookup']),
        speaker: speaker,
      );

      expect(presence.agentState, AIVoiceAgentState.listening);
      expect(presence.statusLabel, 'Listening');
      expect(presence.audioLevel, 0.45);
      expect(presence.isUserSpeaking, isTrue);
      expect(presence.activeSkills, ['order_lookup']);
    });

    test('falls back to conversation state when nobody is speaking', () {
      expect(
        computeVoicePresence(over: false, joined: true, state: ConversationState.listening),
        const VoicePresence(agentState: AIVoiceAgentState.listening, statusLabel: 'Listening'),
      );
      expect(
        computeVoicePresence(over: false, joined: true, state: ConversationState.responding),
        const VoicePresence(agentState: AIVoiceAgentState.thinking, statusLabel: 'Thinking'),
      );
      expect(
        computeVoicePresence(over: false, joined: true, state: const Working(['refund_decision'])),
        const VoicePresence(
          agentState: AIVoiceAgentState.thinking,
          statusLabel: 'Working on refund decision',
          activeSkills: ['refund_decision'],
        ),
      );
      expect(
        computeVoicePresence(over: false, joined: true, state: ConversationState.idle),
        const VoicePresence(agentState: AIVoiceAgentState.idle, statusLabel: 'Ready'),
      );
    });
  });
}
