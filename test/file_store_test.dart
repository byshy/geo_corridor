import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:geo_corridor/src/io/file_store.dart';

FileCorridorStore _store(String path) => FileCorridorStore(
  directory: () async => Directory(path),
  pollInterval: const Duration(milliseconds: 1),
);

Future<void> _count(String path) async {
  final store = _store(path);
  for (var i = 0; i < 50; i++) {
    await store.exclusive(() async {
      final value = int.parse(await store.read('count') ?? '0');
      await Future<void>.delayed(Duration.zero);
      await store.write('count', '${value + 1}');
    });
  }
}

/// Takes the lock and never gives it back.
Future<void> _hang((String, SendPort) args) async {
  final (path, ready) = args;
  final port = ReceivePort();
  await _store(path).exclusive(() async {
    ready.send(null);
    await port.first;
  });
}

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('geo_corridor'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('isolates do not disturb each other', () async {
    final path = directory.path;
    await Future.wait([
      for (var i = 0; i < 6; i++) Isolate.run(() => _count(path)),
      _count(path),
    ]);
    expect(await _store(path).read('count'), '350');
    expect(directory.listSync().map((e) => e.uri.pathSegments.last), ['count']);
  });

  test('waits for a slow holder, and takes over from a dead one', () async {
    final ready = ReceivePort();
    final holder = await Isolate.spawn(_hang, (directory.path, ready.sendPort));
    await ready.first;
    final store = FileCorridorStore(
      directory: () async => directory,
      abandonedAfter: const Duration(milliseconds: 2500),
    );
    var entered = false;
    final waiting = store.exclusive(() async => entered = true);
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(entered, isFalse, reason: 'the holder is alive');
    holder.kill(priority: Isolate.immediate);
    await waiting.timeout(const Duration(seconds: 10));
    expect(entered, isTrue);
  });

  test('the lock of a killed app is not in the way', () async {
    File('${directory.path}/lock.1').writeAsStringSync('old');
    await _store(
      directory.path,
    ).exclusive(() async {}).timeout(const Duration(seconds: 1));
    expect(directory.listSync(), isEmpty);
  });

  test('a failed action frees the lock', () async {
    final store = _store(directory.path);
    await expectLater(
      store.exclusive(() async => throw StateError('x')),
      throwsStateError,
    );
    expect(await store.exclusive(() async => 1), 1);
  });

  test('reading and deleting what is not there', () async {
    final store = _store(directory.path);
    expect(await store.read('nothing'), isNull);
    await store.delete('nothing');
    await store.write('a', 'ä');
    expect(await store.read('a'), 'ä');
    await store.delete('a');
    expect(await store.read('a'), isNull);
  });
}
