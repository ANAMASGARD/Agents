import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:stream_agents_core/stream_agents_core.dart';
import 'package:stream_agents/src/rtc/rtc.dart';
import 'package:stream_agents/src/state/state.dart';
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';

import '_stream_theme_scope.dart';
import 'agent_approval_banner.dart';
import 'agent_builders.dart';
import 'agent_camera_preview.dart';
import 'agent_caption_view.dart';
import 'agent_voice_theme.dart';

/// Visual style for the voice agent visualizer in [AgentVoiceView].
enum AgentVoiceStyle {
  /// Soft drifting orb powered by [AIVoiceGlowView].
  orb,

  /// Flowing audio waveform powered by [AIVoiceWaveView].
  wave,
}

/// Drop-in voice call view powered by an [AIVoiceController].
///
/// Displays an optional local camera preview, an animated voice visualizer ([AgentVoiceStyle.orb]
/// or [AgentVoiceStyle.wave]) with live status label, tail-fitted closed captions, pending tool
/// approval cards, error state with retry, and a voice call control bar (mute, camera toggle,
/// camera lens switch, and leave/end call).
///
/// Every visual region can be replaced individually with a slot builder. Works out of the box
/// inside a plain [MaterialApp] without manual [StreamTheme] or [AgentVoiceTheme] registration.
class AgentVoiceView extends StatelessWidget {
  /// Creates an [AgentVoiceView] bound to [voice].
  const AgentVoiceView({
    super.key,
    required this.voice,
    this.style = AgentVoiceStyle.orb,
    this.showCameraPreview = true,
    this.showCaptions = true,
    this.showApprovalBanner = true,
    this.showStatusLabel = true,
    this.visualizerBuilder,
    this.captionBuilder,
    this.controlsBuilder,
    this.cameraPreviewBuilder,
    this.approvalBuilder,
    this.errorBuilder,
    this.onClose,
  });

  /// Voice controller managing the call lifecycle, presence, captions, camera, and approvals.
  final AIVoiceController voice;

  /// Built-in visualizer style when [visualizerBuilder] is `null`.
  final AgentVoiceStyle style;

  /// Whether to display the local camera preview region.
  final bool showCameraPreview;

  /// Whether to display closed captions.
  final bool showCaptions;

  /// Whether to display pending tool approval cards.
  final bool showApprovalBanner;

  /// Whether to display the agent status label beneath the default visualizer.
  final bool showStatusLabel;

  /// Optional replacement for the default voice visualizer and status label.
  final Widget Function(BuildContext context, AIVoiceSnapshot snapshot)? visualizerBuilder;

  /// Optional replacement for the default [AgentCaptionView].
  final Widget Function(BuildContext context, VoiceCaption? caption)? captionBuilder;

  /// Optional replacement for the default call controls bar.
  final Widget Function(BuildContext context, AIVoiceSnapshot snapshot)? controlsBuilder;

  /// Optional replacement for the default [AgentCameraPreview].
  final Widget Function(BuildContext context, AIVoiceSnapshot snapshot)? cameraPreviewBuilder;

  /// Optional replacement for the default [AgentApprovalBanner].
  final Widget Function(
    BuildContext context,
    ToolApprovalRequest request,
    AIToolApprovalState state,
  )?
  approvalBuilder;

  /// Optional replacement for the default error banner when [AIVoiceSnapshot.failure] is non-null.
  final Widget Function(BuildContext context, AgentsException error, VoidCallback retry)?
  errorBuilder;

  /// Callback invoked when the user taps the end/leave call button.
  ///
  /// Defaults to calling [AIVoiceController.leave].
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return EnsureStreamTheme(
      child: AgentVoiceBuilder(
        controller: voice,
        builder: (context, snapshot, _) {
          final voiceTheme = AgentVoiceTheme.of(context);
          final streamColors = context.streamColorScheme;
          final streamText = context.streamTextTheme;
          final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
          final padding = voiceTheme.contentPadding ?? const EdgeInsets.all(16);

          final hasActiveCameraFeed =
              snapshot.isCameraEnabled &&
              snapshot.call != null &&
              snapshot.localParticipant != null;

          final Widget? cameraWidget;
          if (!showCameraPreview) {
            cameraWidget = null;
          } else if (cameraPreviewBuilder case final buildCamera?) {
            cameraWidget = buildCamera(context, snapshot);
          } else if (hasActiveCameraFeed) {
            cameraWidget = SizedBox(
              height: 220,
              width: double.infinity,
              child: AgentCameraPreview(voice: voice),
            );
          } else {
            cameraWidget = null;
          }

          final colors = snapshot.isUserSpeaking ? voiceTheme.userColors : voiceTheme.agentColors;

          final visualizer =
              visualizerBuilder?.call(context, snapshot) ??
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 16,
                children: [
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320, maxHeight: 320),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: switch (style) {
                          AgentVoiceStyle.orb => AIVoiceGlowView(
                            state: snapshot.agentState,
                            colors: colors,
                            audioLevel: snapshot.presence.audioLevel,
                          ),
                          AgentVoiceStyle.wave => AIVoiceWaveView(
                            state: snapshot.agentState,
                            colors: colors,
                            audioLevel: snapshot.presence.audioLevel,
                          ),
                        },
                      ),
                    ),
                  ),
                  if (showStatusLabel && snapshot.statusLabel.isNotEmpty)
                    AnimatedSwitcher(
                      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
                      child: Text(
                        snapshot.statusLabel,
                        key: ValueKey(snapshot.statusLabel),
                        style: streamText.bodyEmphasis.copyWith(color: streamColors.textSecondary),
                      ),
                    ),
                ],
              );

          void retry() => unawaited(
            voice.start(camera: snapshot.isCameraEnabled, facing: snapshot.cameraFacing),
          );

          final pendingApproval = snapshot.pendingApproval;
          final failure = snapshot.failure;

          return SafeArea(
            child: Padding(
              padding: padding,
              child: Column(
                spacing: 16,
                children: [
                  ?cameraWidget,
                  Expanded(child: Center(child: visualizer)),
                  if (showCaptions)
                    captionBuilder?.call(context, snapshot.caption) ??
                        AgentCaptionView(caption: snapshot.caption),
                  if (showApprovalBanner && pendingApproval != null)
                    approvalBuilder?.call(context, pendingApproval, snapshot.approvalState) ??
                        AgentApprovalBanner(
                          request: pendingApproval,
                          state: snapshot.approvalState,
                          onApprove: (req) => unawaited(voice.approve(req)),
                          onDecline: (req) => unawaited(voice.decline(req)),
                        ),
                  if (failure != null)
                    errorBuilder?.call(context, failure, retry) ??
                        _DefaultVoiceErrorBanner(error: failure, onRetry: retry),
                  controlsBuilder?.call(context, snapshot) ??
                      _DefaultVoiceControls(
                        voice: voice,
                        snapshot: snapshot,
                        voiceTheme: voiceTheme,
                        onClose: onClose ?? () => unawaited(voice.leave()),
                      ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DefaultVoiceControls extends StatelessWidget {
  const _DefaultVoiceControls({
    required this.voice,
    required this.snapshot,
    required this.voiceTheme,
    required this.onClose,
  });

  final AIVoiceController voice;
  final AIVoiceSnapshot snapshot;
  final AgentVoiceTheme voiceTheme;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final spacing = voiceTheme.controlSpacing ?? 24;
    final defaultBg = voiceTheme.controlBackgroundColor ?? Colors.grey.shade200;
    final defaultFg = voiceTheme.controlForegroundColor ?? Colors.black87;
    final activeBg =
        voiceTheme.activeControlBackgroundColor ?? Theme.of(context).colorScheme.primary;
    final activeFg = voiceTheme.activeControlForegroundColor ?? Colors.white;
    final endBg = voiceTheme.endCallBackgroundColor ?? Colors.red;
    final endFg = voiceTheme.endCallForegroundColor ?? Colors.white;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: spacing,
      children: [
        _ControlButton(
          icon: snapshot.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
          tooltip: snapshot.isMuted ? 'Unmute' : 'Mute',
          backgroundColor: snapshot.isMuted ? activeBg : defaultBg,
          foregroundColor: snapshot.isMuted ? activeFg : defaultFg,
          isSelected: snapshot.isMuted,
          onPressed: () => unawaited(voice.toggleMute()),
        ),
        _ControlButton(
          icon: snapshot.isCameraEnabled ? Icons.videocam_rounded : Icons.videocam_off_rounded,
          tooltip: snapshot.isCameraEnabled ? 'Turn camera off' : 'Turn camera on',
          backgroundColor: snapshot.isCameraEnabled ? activeBg : defaultBg,
          foregroundColor: snapshot.isCameraEnabled ? activeFg : defaultFg,
          isSelected: snapshot.isCameraEnabled,
          onPressed: () => unawaited(voice.toggleCamera()),
        ),
        if (snapshot.isCameraEnabled)
          _ControlButton(
            icon: Icons.cameraswitch_rounded,
            tooltip: 'Switch camera',
            backgroundColor: defaultBg,
            foregroundColor: defaultFg,
            onPressed: () => unawaited(voice.switchCamera()),
          ),
        _ControlButton(
          icon: Icons.call_end_rounded,
          tooltip: 'End call',
          backgroundColor: endBg,
          foregroundColor: endFg,
          onPressed: onClose,
        ),
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.tooltip,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.onPressed,
    this.isSelected = false,
  });

  final IconData icon;
  final String tooltip;
  final Color backgroundColor;
  final Color foregroundColor;
  final VoidCallback onPressed;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: tooltip,
      child: Material(
        color: backgroundColor,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          tooltip: tooltip,
          iconSize: 26,
          padding: const EdgeInsets.all(14),
          color: foregroundColor,
          icon: Icon(icon),
          onPressed: onPressed,
        ),
      ),
    );
  }
}

class _DefaultVoiceErrorBanner extends StatelessWidget {
  const _DefaultVoiceErrorBanner({required this.error, required this.onRetry});

  final AgentsException error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.streamColorScheme;
    final textTheme = context.streamTextTheme;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.backgroundSurfaceSubtle,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.accentError.withValues(alpha: 0.4)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            spacing: 8,
            children: [
              Icon(Icons.error_outline_rounded, size: 18, color: colors.accentError),
              Expanded(
                child: Text(
                  error.message,
                  style: textTheme.captionDefault.copyWith(color: colors.accentError),
                ),
              ),
              TextButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ),
    );
  }
}
