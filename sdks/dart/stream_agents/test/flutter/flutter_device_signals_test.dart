import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents/src/core/core.dart';
import 'package:stream_agents/src/flutter/flutter.dart';

void main() {
  group('FlutterDeviceSignals', () {
    setUp(() {
      deviceSignals = NoopDeviceSignals.new;
    });

    tearDown(() {
      deviceSignals = NoopDeviceSignals.new;
    });

    test('pure-Dart default is NoopDeviceSignals and safely ignores listen/cancel', () {
      final signals = deviceSignals();
      expect(signals, isA<NoopDeviceSignals>());

      final emitted = <DeviceSignal>[];
      signals.listen(emitted.add, onCall: () => false);
      signals.cancel();
      expect(emitted, isEmpty);
    });

    test('ensureFlutterDeviceSignals registers AppAndNetwork when default', () {
      ensureFlutterDeviceSignals();

      expect(deviceSignals, AppAndNetwork.new);
      expect(deviceSignals(), isA<AppAndNetwork>());
    });

    test('ensureFlutterDeviceSignals is idempotent', () {
      ensureFlutterDeviceSignals();
      ensureFlutterDeviceSignals();

      expect(deviceSignals, AppAndNetwork.new);
    });

    test('ensureFlutterDeviceSignals does not clobber a custom override', () {
      deviceSignals = _FakeDeviceSignals.new;

      ensureFlutterDeviceSignals();

      expect(deviceSignals, _FakeDeviceSignals.new);
      expect(deviceSignals(), isA<_FakeDeviceSignals>());
    });

    test('initStreamAgentsFlutter registers AppAndNetwork without clobbering custom', () {
      initStreamAgentsFlutter();
      expect(deviceSignals, AppAndNetwork.new);

      deviceSignals = _FakeDeviceSignals.new;
      initStreamAgentsFlutter();
      expect(deviceSignals, _FakeDeviceSignals.new);
    });

    test('StreamAgentsFlutter.ensureInitialized registers AppAndNetwork without clobbering', () {
      StreamAgentsFlutter.ensureInitialized();
      expect(deviceSignals, AppAndNetwork.new);

      deviceSignals = _FakeDeviceSignals.new;
      StreamAgentsFlutter.ensureInitialized();
      expect(deviceSignals, _FakeDeviceSignals.new);
    });

    test('AppAndNetwork gracefully handles missing WidgetsBinding and cancel', () {
      final signals = AppAndNetwork();
      final emitted = <DeviceSignal>[];

      signals.listen(emitted.add, onCall: () => false);
      signals.cancel();
      // Calling cancel a second time is safe.
      signals.cancel();

      expect(emitted, isEmpty);
    });

    test('AppAndNetwork cancel before listen is safe', () {
      final signals = AppAndNetwork();

      expect(signals.cancel, returnsNormally);
    });
  });
}

final class _FakeDeviceSignals implements DeviceSignals {
  @override
  void listen(void Function(DeviceSignal signal) signal, {required bool Function() onCall}) {}

  @override
  void cancel() {}
}
