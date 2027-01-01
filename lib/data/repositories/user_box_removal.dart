// External dependencies
import 'package:hive_ce/hive.dart';
import 'package:logger/logger.dart';

/// Removes one user row from a provider box and compacts the deleted frames
/// away.
///
/// Hive's `Box.delete` commits the tombstone and then runs the box's automatic
/// compaction; an error in that compaction escapes `delete` even though the row
/// is already gone. Treat a delete error as fatal only while the row is still
/// stored, and always attempt the explicit compaction afterwards — also when
/// the row was already missing, so a retry clears leftovers from a previous
/// failed compaction.
class UserBoxRemoval {
  const UserBoxRemoval._();

  static Future<void> remove<T>({
    required Box<T> box,
    required String name,
    required String boxLabel,
    required Logger logger,
  }) async {
    if (box.containsKey(name)) {
      try {
        await box.delete(name);
        logger.i("Removed user $name from the $boxLabel");
      } catch (error, stackTrace) {
        if (box.containsKey(name)) rethrow;
        logger.e(
          "Delete of $name reported an error after the row was removed; continuing",
          error: error,
          stackTrace: stackTrace,
        );
      }
    } else {
      logger.w("User $name is not stored in the $boxLabel, nothing to remove");
    }
    await _compact(box: box, name: name, boxLabel: boxLabel, logger: logger);
  }

  /// Hive keeps older frames in the file until compaction, including the
  /// deleted row's tokens; a compaction failure is logged and never fails the
  /// unlink.
  static Future<void> _compact<T>({
    required Box<T> box,
    required String name,
    required String boxLabel,
    required Logger logger,
  }) async {
    try {
      await box.compact();
    } catch (error, stackTrace) {
      logger.e(
        "Could not compact the $boxLabel after removing $name",
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
