import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import '../core/log.dart';
import '../core/ports.dart';

/// Keeps the state in files of the app.
class FileCorridorStore implements CorridorStore {
  FileCorridorStore({
    Future<Directory> Function()? directory,
    this.pollInterval = const Duration(milliseconds: 25),
    this.heartbeat = const Duration(milliseconds: 500),
    this.abandonedAfter = const Duration(seconds: 3),
  }) : _directory = directory ?? _defaultDirectory;

  final Future<Directory> Function() _directory;
  final Duration pollInterval;

  /// How often the holder of the lock shows that it is alive, and how long
  /// others wait without a sign before they take the lock. Swiping the app away
  /// often stops it while it holds the lock, so the next event waits this long.
  final Duration heartbeat;
  final Duration abandonedAfter;

  static Future<Directory> _defaultDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/geo_corridor');
  }

  Directory? _opened;

  /// The last action of this isolate. Actions wait for it, not for the file.
  Future<void> _last = Future.value();

  Future<Directory> _open() async {
    final opened = _opened;
    if (opened != null) return opened;
    final directory = await _directory();
    await directory.create(recursive: true);
    return _opened = directory;
  }

  Future<File> _file(String name) async =>
      File('${(await _open()).path}/$name');

  @override
  Future<T> exclusive<T>(Future<T> Function() action) {
    final result = _last.then((_) => _locked(action));
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// The app and the background handler are isolates of one process, and file
  /// locks of the OS only keep processes apart. So the lock is a file that only
  /// one of them can create.
  Future<T> _locked<T>(Future<T> Function() action) async {
    // With the process id in the name, the lock of a killed app is not in the
    // way of the next one.
    final lock = await _file('lock.$pid');
    final token =
        '${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(1 << 32)}';
    await _acquire(lock, token);

    var beat = 0;
    final timer = Timer.periodic(heartbeat, (_) {
      try {
        if (lock.readAsStringSync().startsWith(token)) {
          lock.writeAsStringSync('$token ${++beat}');
        }
      } on FileSystemException {
        // Taken over or gone. The action still has to finish.
      }
    });
    try {
      return await action();
    } finally {
      timer.cancel();
      try {
        if (lock.readAsStringSync().startsWith(token)) lock.deleteSync();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  static final _random = Random();

  Future<void> _acquire(File lock, String token) async {
    String? seen;
    // Counted in own waiting time, not by the clock: while iOS suspends the
    // app, a holder cannot show that it is alive.
    var silentFor = Duration.zero;
    while (true) {
      try {
        lock.createSync(exclusive: true);
        lock.writeAsStringSync(token);
        _removeOldLocks(lock);
        return;
      } on PathExistsException {
        // Someone else has it.
      }
      String? content;
      try {
        content = lock.readAsStringSync();
      } on FileSystemException {
        continue; // Just released.
      }
      if (content != seen) {
        seen = content;
        silentFor = Duration.zero;
      } else if (silentFor >= abandonedAfter) {
        // The isolate that held it was stopped. Renaming works for only one of
        // the isolates that notice.
        try {
          lock.renameSync('${lock.path}.$token').deleteSync();
          corridorLog(() => 'took over the lock of a stopped isolate');
        } on FileSystemException {
          // Another one was first.
        }
        seen = null;
        silentFor = Duration.zero;
        continue;
      }
      await Future<void>.delayed(pollInterval);
      silentFor += pollInterval;
    }
  }

  void _removeOldLocks(File own) {
    for (final entry in own.parent.listSync()) {
      final name = entry.uri.pathSegments.last;
      if (name.startsWith('lock.') && !name.startsWith('lock.$pid')) {
        try {
          entry.deleteSync();
        } on FileSystemException {
          // Not worth failing for.
        }
      }
    }
  }

  @override
  Future<String?> read(String name) async {
    try {
      return await (await _file(name)).readAsString();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> write(String name, String content) async {
    final file = await _file(name);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(content, flush: true);
    await temporary.rename(file.path);
  }

  @override
  Future<void> delete(String name) async {
    try {
      await (await _file(name)).delete();
    } on PathNotFoundException {
      // Nothing to delete.
    }
  }
}
