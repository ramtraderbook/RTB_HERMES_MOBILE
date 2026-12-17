const int roomNameMaxChars = 200;

/// The default name is the chosen bots' display names in seat order.
String defaultRoomName(Iterable<String> names) {
  final name = names.map((value) => value.trim()).where((v) => v.isNotEmpty).join(', ');
  final runes = name.runes.toList();
  if (runes.length <= roomNameMaxChars) return name;
  final head = String.fromCharCodes(runes.take(roomNameMaxChars - 1));
  return '${head.replaceFirst(RegExp(r'[,\s]+$'), '')}…';
}
