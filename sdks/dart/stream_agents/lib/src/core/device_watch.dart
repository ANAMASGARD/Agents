import 'dart:async';

import 'package:meta/meta.dart';

import 'recovery.dart';

/// How long a socket is kept once the app is in the background, so a reply in flight or a tool
/// running can finish.
const _backgroundGrace = Duration(seconds: 10);

/// How long a socket waits, once the network came back on cellular after the device was
/// offline, for Wi-Fi to take its place: on phones that hold both, Wi-Fi follows cellular a few
/// seconds later.
const _networkSettle = Duration(seconds: 5);

/// What the device says of its network and of the app, handed on as [DeviceSignal]s.
abstract interface class DeviceSignals {
  /// Starts handing on what the device says to [signal]: first what it is doing now, then each
  /// change. [onCall] says whether the session is on a call now.
  void listen(void Function(DeviceSignal signal) signal, {required bool Function() onCall});

  /// Stops handing anything on.
  void cancel();
}

/// A [DeviceSignals] that emits nothing, used as the pure-Dart default when no platform bridge
/// is registered.
final class NoopDeviceSignals implements DeviceSignals {
  const NoopDeviceSignals();

  @override
  void listen(void Function(DeviceSignal signal) signal, {required bool Function() onCall}) {}

  @override
  void cancel() {}
}

/// Where a session's watch gets what the device says of its network and app lifecycle.
///
/// Defaults to [NoopDeviceSignals] in pure Dart. Flutter apps register `AppAndNetwork` via
/// `ensureFlutterDeviceSignals()`.
@internal
DeviceSignals Function() deviceSignals = NoopDeviceSignals.new;

/// Watches the device for one session: hands [recovery] what the device says, and acts on what
/// it decides, letting the socket go through [lost] and timing the waits it asks for.
final class DeviceWatch {
  DeviceWatch(this.recovery, {required this.onCall, required this.lost})
    : _signals = deviceSignals();

  final Recovery recovery;
  final bool Function() onCall;
  final void Function(String reason) lost;
  final DeviceSignals _signals;
  Timer? _grace;
  Timer? _settling;
  bool _stopped = false;

  /// Starts watching. Once only, and never after [stop].
  void start() {
    if (_stopped) return;
    _signals.listen(_on, onCall: onCall);
  }

  /// Stops watching, and every wait it was timing.
  void stop() {
    if (_stopped) return;
    _stopped = true;
    _signals.cancel();
    _grace?.cancel();
    _settling?.cancel();
  }

  void _on(DeviceSignal signal) {
    if (_stopped) return;
    final decision = recovery.on(signal);
    switch (decision) {
      case Decision.timeGrace:
        _grace?.cancel();
        _grace = Timer(_backgroundGrace, () => _on(const GraceOver()));
      case Decision.settle:
        _settling?.cancel();
        _settling = Timer(_networkSettle, () => _on(const Settled()));
      case _ when recovery.letsGo(decision, onCall: onCall()):
        lost(switch (signal) {
          GraceOver() => 'the app has been in the background for ${_backgroundGrace.inSeconds}s',
          NetworkLost() => 'the network went away',
          _ => 'the device moved to another network',
        });
      default:
        break;
    }
  }
}
