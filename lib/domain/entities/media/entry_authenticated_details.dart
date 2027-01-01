/// Details reply that carries whether its list entry came from an
/// authenticated read of the logged-in user's own provider.
///
/// A reply fetched anonymously (expired or refused token) has no
/// `my_list_status`; its empty entry must not seed the list editor as "read".
abstract interface class EntryAuthenticatedDetails {
  bool get entryAuthenticated;
}
