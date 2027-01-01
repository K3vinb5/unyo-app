/// A list-entry read, as handed out by [ListEntryFreshness.beginRead].
typedef ListEntryReadToken = ({int titleId, int generation, bool duringWrite});

/// Tracks which list-entry reads may still be published after writes.
///
/// A read is fresh only when no write to the same title was running when it
/// began, and none has begun or ended since. Titles are independent: a save on
/// one never invalidates the first read of the next title opened on the page.
class ListEntryFreshness {
  final Map<int, int> _generations = <int, int>{};

  /// Running writes per title. Leaving a title and coming back allows a second
  /// save while the first is still in flight.
  final Map<int, int> _activeWrites = <int, int>{};

  int _generationOf(int titleId) => _generations[titleId] ?? 0;

  bool _isWriting(int titleId) => (_activeWrites[titleId] ?? 0) > 0;

  /// Call before the request is sent.
  ListEntryReadToken beginRead(int titleId) =>
      (titleId: titleId, generation: _generationOf(titleId), duringWrite: _isWriting(titleId));

  void beginWrite(int titleId) {
    _activeWrites[titleId] = (_activeWrites[titleId] ?? 0) + 1;
    _generations[titleId] = _generationOf(titleId) + 1;
  }

  /// Call when the write ended, whether it succeeded or not.
  void endWrite(int titleId) {
    final int running = (_activeWrites[titleId] ?? 0) - 1;
    if (running > 0) {
      _activeWrites[titleId] = running;
    } else {
      _activeWrites.remove(titleId);
    }
    _generations[titleId] = _generationOf(titleId) + 1;
  }

  bool isFresh(ListEntryReadToken token) =>
      !token.duringWrite && !_isWriting(token.titleId) && token.generation == _generationOf(token.titleId);
}
