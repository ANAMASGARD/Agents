// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:stream_agents/src/rtc/rtc.dart';
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';

import '_stream_theme_scope.dart';
import 'agent_approval_banner.dart';
import 'agent_caption_view.dart';
import 'agent_voice_theme.dart';
import 'agent_voice_view.dart';

Widget _previewFrame({required Widget child}) => EnsureStreamTheme(
  child: Material(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Center(child: child),
    ),
  ),
);

Widget _voiceStatePreview({
  required AIVoiceAgentState state,
  required String statusLabel,
  AgentVoiceStyle style = AgentVoiceStyle.orb,
  bool isUserSpeaking = false,
}) {
  return _previewFrame(
    child: Builder(
      builder: (context) {
        final voiceTheme = AgentVoiceTheme.of(context);
        final colors = isUserSpeaking ? voiceTheme.userColors : voiceTheme.agentColors;
        return Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            SizedBox.square(
              dimension: 180,
              child: switch (style) {
                AgentVoiceStyle.orb => AIVoiceGlowView(state: state, colors: colors),
                AgentVoiceStyle.wave => AIVoiceWaveView(state: state, colors: colors),
              },
            ),
            Text(statusLabel, style: context.streamTextTheme.bodyEmphasis),
          ],
        );
      },
    ),
  );
}

/// Widget preview of the voice visualizer in the idle state.
@Preview(group: 'Voice Visualizer', name: 'Orb - Idle', size: Size(260, 260))
Widget agentVoiceIdlePreview() =>
    _voiceStatePreview(state: AIVoiceAgentState.idle, statusLabel: 'Ready');

/// Widget preview of the voice visualizer in the listening state.
@Preview(group: 'Voice Visualizer', name: 'Orb - Listening', size: Size(260, 260))
Widget agentVoiceListeningPreview() => _voiceStatePreview(
  state: AIVoiceAgentState.listening,
  statusLabel: 'Listening',
  isUserSpeaking: true,
);

/// Widget preview of the voice visualizer in the thinking state.
@Preview(group: 'Voice Visualizer', name: 'Orb - Thinking', size: Size(260, 260))
Widget agentVoiceThinkingPreview() =>
    _voiceStatePreview(state: AIVoiceAgentState.thinking, statusLabel: 'Thinking');

/// Widget preview of the voice visualizer in the speaking state.
@Preview(group: 'Voice Visualizer', name: 'Orb - Speaking', size: Size(260, 260))
Widget agentVoiceSpeakingPreview() =>
    _voiceStatePreview(state: AIVoiceAgentState.speaking, statusLabel: 'Speaking');

/// Widget preview of the wave voice visualizer in the speaking state.
@Preview(group: 'Voice Visualizer', name: 'Wave - Speaking', size: Size(260, 260))
Widget agentVoiceWaveSpeakingPreview() => _voiceStatePreview(
  state: AIVoiceAgentState.speaking,
  statusLabel: 'Speaking',
  style: AgentVoiceStyle.wave,
);

/// Widget preview of [AgentApprovalBanner] in the idle state.
@Preview(group: 'Approval Banner', name: 'Idle', size: Size(360, 200))
Widget agentApprovalBannerIdlePreview() => _previewFrame(
  child: AgentApprovalBanner.fromApproval(
    approval: const AIToolApproval(
      title: 'Issue refund for order A-1042?',
      reason: 'to refund the damaged item from your delivery',
      message: 'Refunds \$42.00 back to your original payment method.',
      allowTitle: 'Approve refund',
      declineTitle: 'Decline',
    ),
    onApprove: () {},
    onDecline: () {},
  ),
);

/// Widget preview of [AgentApprovalBanner] while submitting an approval.
@Preview(group: 'Approval Banner', name: 'Submitting', size: Size(360, 200))
Widget agentApprovalBannerSendingPreview() => _previewFrame(
  child: AgentApprovalBanner.fromApproval(
    approval: const AIToolApproval(
      title: 'Share your current location?',
      message: 'Only your city is shared with the agent.',
    ),
    state: const AIToolApprovalSending(AIToolApprovalDecision.allowed),
    onApprove: () {},
    onDecline: () {},
  ),
);

/// Widget preview of [AgentApprovalBanner] after a failed submission.
@Preview(group: 'Approval Banner', name: 'Failed', size: Size(360, 220))
Widget agentApprovalBannerFailedPreview() => _previewFrame(
  child: AgentApprovalBanner.fromApproval(
    approval: const AIToolApproval(
      title: 'Create calendar reminder?',
      message: 'Adds "Call mum" at 6:00 PM today.',
    ),
    state: const AIToolApprovalFailed(AIToolApprovalDecision.allowed, 'Network offline'),
    onApprove: () {},
    onDecline: () {},
  ),
);

/// Widget preview of [AgentCaptionView] for an agent transcript.
@Preview(group: 'Caption View', name: 'Agent Caption', size: Size(360, 140))
Widget agentCaptionAgentPreview() => _previewFrame(
  child: const AgentCaptionView(
    caption: VoiceCaption(
      text: 'Your order A-1042 is out for delivery and should arrive before 5 PM today.',
      isUser: false,
    ),
  ),
);

/// Widget preview of [AgentCaptionView] for a long user transcript demonstrating 2-line tail fit.
@Preview(group: 'Caption View', name: 'User Caption (Long Tail-Fit)', size: Size(320, 140))
Widget agentCaptionUserLongPreview() => _previewFrame(
  child: const AgentCaptionView(
    caption: VoiceCaption(
      text:
          'I ordered two ceramic mugs last Tuesday and one of them arrived cracked in the box, '
          'could you check whether a replacement can ship out tomorrow morning?',
      isUser: true,
    ),
  ),
);
