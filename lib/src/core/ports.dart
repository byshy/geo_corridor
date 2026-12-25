import 'fence.dart';

/// What the package needs from the OS to monitor fences. Ids are unique in the
/// whole app; adding an id again replaces it.
abstract interface class FenceMonitor {
  /// Adds [fences] with the ids [idOf] gives them, the most important first,
  /// and returns the keys of those that were added.
  ///
  /// A fence the device is already in must be reported as entered. Those with
  /// a key in [probes] must also be reported as left when the device is
  /// outside from the start, to learn its location from. Both also hold for
  /// those in [again], which may be registered already.
  Future<Set<String>> add(
    List<Fence> fences,
    String Function(String key) idOf, {
    Set<String> probes = const {},
    Set<String> again = const {},
  });

  /// Returns whether [id] is no longer monitored.
  Future<bool> remove(String id);

  /// Starts the service again when the OS started the app for a fence and nothing
  /// in this process has done so yet.
  Future<void> ensureService(SavedService service);

  /// Ends what keeps the app monitoring in the background.
  /// Must let a background handler that is running finish.
  Future<void> stopService();
}

/// What the background handler needs to start the service without the app: it
/// has no access to the `CorridorService` of the app.
class SavedService {
  const SavedService({required this.callbackHandle, required this.updateMode});

  /// Of the app's `callbackDispatcher`. No longer valid when an update of the
  /// app renamed or moved that function.
  final int callbackHandle;
  final String updateMode;

  Map<String, Object?> toJson() => {
    'callbackHandle': callbackHandle,
    'updateMode': updateMode,
  };

  static SavedService? fromJson(Map<String, Object?>? json) => json == null
      ? null
      : SavedService(
          callbackHandle: json['callbackHandle']! as int,
          updateMode: json['updateMode']! as String,
        );
}

/// Where the package keeps its state. The app and the background handler run
/// in different isolates and share nothing but this.
abstract interface class CorridorStore {
  /// Runs [action] while no other isolate of the app is inside [exclusive].
  Future<T> exclusive<T>(Future<T> Function() action);

  Future<String?> read(String name);

  /// Replaces the content all at once: a reader never sees half of it.
  Future<void> write(String name, String content);

  Future<void> delete(String name);
}
