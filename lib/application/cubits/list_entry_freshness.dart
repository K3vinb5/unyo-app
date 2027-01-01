/// Tracks which list-entry reads may still be published after writes.
///
/// A read token is fresh only when no write was running when the read began,
/// and no write has begun or ended since.
class ListEntryFreshness {
  int _generation = 0;
  bool _writeActive = false;

  int beginRead() {
    if (_writeActive) return -_generation - 1;
    return _generation;
  }

  void beginWrite() {
    _writeActive = true;
    _generation++;
  }

  void endWrite() {
    _writeActive = false;
    _generation++;
  }

  bool isFresh(int token) => token >= 0 && !_writeActive && token == _generation;
}
