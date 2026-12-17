/// Encrypted draft text for places other than the active composer.
/// A null thread ID is the room itself. Empty text clears a slot.
abstract interface class RoomThreadDraftStore {
  Future<String> loadParked(String? threadId);
  Future<void> saveParked(String? threadId, String text);
}
