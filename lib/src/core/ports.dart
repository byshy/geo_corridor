import 'fence.dart';

/// What the package needs from the OS to monitor fences. Ids are unique in the
/// whole app; adding an id again replaces it.
abstract interface class FenceMonitor {
  /// Adds [fences] with the ids [idOf] gives them, the most important first,
  /// and returns the keys of those that were added.
  ///
  /// A fence the device is already in must be reported as entered. The one
  /// with the key [probe] must also be reported as left when the device is
  /// outside, so that there is at least one event to learn its location from.
  Future<Set<String>> add(
    List<Fence> fences,
    String Function(String key) idOf, {
    String? probe,
  });

  /// Returns whether [id] is no longer monitored.
  Future<bool> remove(String id);

  /// Ends what keeps the app monitoring in the background.
  Future<void> stopService();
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
