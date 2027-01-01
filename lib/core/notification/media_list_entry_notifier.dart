import 'package:logger/logger.dart';
import 'package:rxdart/rxdart.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';

class MediaListEntryNotifier {
  final BehaviorSubject<MediaListEntry> _mediaListEntrySubject;
  final BehaviorSubject<bool> _entryReadSubject;
  final _logger = sl<Logger>();

  MediaListEntryNotifier()
      : _mediaListEntrySubject = BehaviorSubject.seeded(MediaListEntryModel.empty()),
        _entryReadSubject = BehaviorSubject.seeded(false);

  // Public stream for Cubits to subscribe
  Stream<MediaListEntry> get mediaListEntryStream => _mediaListEntrySubject.stream;

  /// Whether the current entry was actually read from the user provider.
  /// An empty entry with no successful read must never be written back.
  Stream<bool> get entryReadStream => _entryReadSubject.stream;

  bool get currentEntryRead => _entryReadSubject.value;

  void updateSelectedMediaListEntry(MediaListEntry mediaListEntry, {required bool entryRead}) {
    _logger.d("MediaListEntry notifier updated with: $mediaListEntry (read: $entryRead)");
    _mediaListEntrySubject.add(mediaListEntry);
    _entryReadSubject.add(entryRead);
  }

  MediaListEntry get currentMediaListEntry => _mediaListEntrySubject.value;

  void dispose() {
    _mediaListEntrySubject.close();
    _entryReadSubject.close();
  }
}
