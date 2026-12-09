final class InboxItem {
  const InboxItem({required this.sessionId, required this.jobId, required this.jobName, required this.deliveredAt, required this.preview, required this.unread, required this.running});
  final String sessionId;
  final String jobId;
  final String jobName;
  final DateTime deliveredAt;
  final String preview;
  final bool unread;
  final bool running;

  factory InboxItem.fromJson(Map<String, dynamic> json) {
    final sessionId = json['session_id'];
    final jobId = json['job_id'];
    final jobName = json['job_name'];
    final deliveredAt = json['delivered_at'];
    final preview = json['preview'];
    final unread = json['unread'];
    final running = json['running'];
    if (sessionId is! String || sessionId.isEmpty || jobId is! String || jobName is! String || deliveredAt is! num || !deliveredAt.isFinite || deliveredAt < 0 || deliveredAt > 8640000000000 || preview is! String || unread is! bool || running is! bool) {
      throw const FormatException('Invalid inbox item');
    }
    return InboxItem(sessionId: sessionId, jobId: jobId, jobName: jobName, deliveredAt: DateTime.fromMillisecondsSinceEpoch((deliveredAt * 1000).round(), isUtc: true), preview: preview, unread: unread, running: running);
  }
}
