/// Receives one line for everything the package does. See `GeoCorridor.logger`.
typedef CorridorLogger = void Function(String message);

/// Of this isolate only.
CorridorLogger? corridorLogger;

void corridorLog(String Function() message) {
  final logger = corridorLogger;
  if (logger == null) return;
  try {
    logger(message());
  } catch (_) {
    // A logger that fails must not stop the tracking.
  }
}
