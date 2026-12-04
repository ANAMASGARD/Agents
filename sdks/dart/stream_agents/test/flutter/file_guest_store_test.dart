import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_agents_core/stream_agents_core.dart';
import 'package:stream_agents/src/flutter/flutter.dart';

void main() {
  group('FileGuestStore', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('file_guest_store_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    String pathIn(String relative) => '${tempDir.path}${Platform.pathSeparator}$relative';

    test('implements GuestStore', () {
      final store = FileGuestStore(pathIn('guest.json'));
      expect(store, isA<GuestStore>());
    });

    test('read returns null when file does not exist', () async {
      final store = FileGuestStore(pathIn('missing.json'));
      expect(await store.read(), isNull);
    });

    test('read returns null when parent directory does not exist', () async {
      final store = FileGuestStore(pathIn('nested/dir/missing.json'));
      expect(await store.read(), isNull);
    });

    test('write creates parent directories and persists UTF-8 payload', () async {
      final store = FileGuestStore(pathIn('deep/nested/guest.json'));
      const payload = '{"id":"g-1","token":"tok_αβγ_🚀","refresh_secret":"sec-1"}';

      await store.write(payload);

      expect(await store.read(), payload);
    });

    test('write overwrites existing value atomically without leaving temp files', () async {
      final filePath = pathIn('guest.json');
      final store = FileGuestStore(filePath);

      await store.write('{"id":"g-1","token":"first"}');
      await store.write('{"id":"g-2","token":"second"}');

      expect(await store.read(), '{"id":"g-2","token":"second"}');
      final entries = tempDir.listSync().map((e) => e.path).toList();
      expect(entries, [filePath]);
    });

    test('clear deletes the file so subsequent reads return null', () async {
      final filePath = pathIn('guest.json');
      final store = FileGuestStore(filePath);

      await store.write('{"id":"g-1","token":"tok"}');
      expect(await File(filePath).exists(), isTrue);

      await store.clear();

      expect(await File(filePath).exists(), isFalse);
      expect(await store.read(), isNull);
    });

    test('clear ignores missing file and missing parent directory', () async {
      final missingFile = FileGuestStore(pathIn('absent.json'));
      final missingDir = FileGuestStore(pathIn('no/such/dir/guest.json'));

      await expectLater(missingFile.clear(), completes);
      await expectLater(missingDir.clear(), completes);
    });
  });
}
