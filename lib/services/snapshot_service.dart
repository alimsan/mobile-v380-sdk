import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

class SnapshotService {
  Future<String> savePng(String cameraName, Uint8List pngBytes) async {
    final baseDir = await getApplicationDocumentsDirectory();
    final snapDir = Directory('${baseDir.path}/snapshots');
    if (!await snapDir.exists()) {
      await snapDir.create(recursive: true);
    }

    final safeName = cameraName
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    final now = DateTime.now();
    final stamp =
        '${now.year}${_two(now.month)}${_two(now.day)}_${_two(now.hour)}${_two(now.minute)}${_two(now.second)}';
    final file = File('${snapDir.path}/cctv_${safeName}_$stamp.png');
    await file.writeAsBytes(pngBytes, flush: true);
    return file.path;
  }

  String _two(int v) => v.toString().padLeft(2, '0');
}
