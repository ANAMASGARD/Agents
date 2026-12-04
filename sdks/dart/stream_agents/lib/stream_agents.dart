/// The client for Stream Agents.
///
/// Start from [StreamAgents]. `session.chat()` answers the Stream Chat channel a conversation
/// is kept in, [aiConversation] shows it with Stream Chat's AI components, and [VoiceSession]
/// joins the agent's call over Stream Video so the conversation can be spoken.
library;

export 'src/chat/chat.dart';
// Only the SDK writes the state it shows and wires internal device signals.
export 'src/core/core.dart'
    hide
        Background,
        DeviceSignal,
        DeviceSignals,
        Foreground,
        GraceOver,
        LiveValueController,
        NetworkAvailable,
        NetworkLost,
        NoopDeviceSignals,
        Settled,
        Watching,
        deviceSignals;
export 'src/flutter/flutter.dart';
export 'src/rtc/rtc.dart';
export 'src/state/state.dart';
export 'src/ui/ui.dart';
