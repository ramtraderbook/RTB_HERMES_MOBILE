import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart' show XFile;

final class TestPickedFile extends PlatformFile {
  TestPickedFile({required this.name, required this.size, this.path, this.bytes, this.readStream});
  @override
  final String name;
  final int size;
  @override
  final String? path;
  final Uint8List? bytes;
  final Stream<List<int>>? readStream;
  @override
  Uri get uri => path == null ? Uri() : Uri.file(path!);
  @override
  XFile get xFile => path == null ? XFile.fromData(bytes ?? Uint8List(0), name: name) : XFile(path!, name: name);
  @override
  int? lengthSync() => size;
  @override
  Future<int?> length() async => size;
  @override
  Future<Uint8List> readAsBytes() async => bytes ?? await File(path!).readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() => readStream != null
      ? readStream!.map(Uint8List.fromList)
      : bytes != null ? Stream.value(bytes!) : File(path!).openRead().map(Uint8List.fromList);
}
