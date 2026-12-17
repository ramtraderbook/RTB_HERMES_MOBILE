/// Read-only team context from `groups.state`. Older gateways omit it.
final class RoomContext {
  final String purpose;
  final String notes;
  final String routing;
  final String leadMemberId;

  const RoomContext._(this.purpose, this.notes, this.routing, this.leadMemberId);

  @override
  bool operator ==(Object other) =>
      other is RoomContext && purpose == other.purpose && notes == other.notes &&
      routing == other.routing && leadMemberId == other.leadMemberId;

  @override
  int get hashCode => Object.hash(purpose, notes, routing, leadMemberId);

  static RoomContext? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final purpose = raw['purpose'];
    final notes = raw['notes'];
    final routing = raw['routing'];
    final lead = raw['lead_member_id'];
    if (purpose is! String || notes is! String) return null;
    return RoomContext._(
      purpose.trim(),
      notes.trim(),
      routing is String && routing.isNotEmpty ? routing : 'everyone',
      lead is String ? lead : '',
    );
  }
}
