import 'dart:typed_data';
import 'dart:ui' as ui;

class ThumbnailFrameValidator {
  static const int minJpegBytes = 1500;

  static bool hasVisualDetail(Uint8List rgba) {
    final pixelCount = rgba.length ~/ 4;
    if (pixelCount <= 0) return false;

    final lumas = Uint8List(pixelCount);
    int minLuma = 255;
    int maxLuma = 0;
    int sumLuma = 0;

    for (int i = 0; i < pixelCount; i++) {
      final off = i * 4;
      final r = rgba[off];
      final g = rgba[off + 1];
      final b = rgba[off + 2];
      final luma = (77 * r + 150 * g + 29 * b) >> 8;
      lumas[i] = luma;
      if (luma < minLuma) minLuma = luma;
      if (luma > maxLuma) maxLuma = luma;
      sumLuma += luma;
    }

    if (maxLuma < 24 || (maxLuma - minLuma) < 28) {
      return false;
    }

    final mean = sumLuma / pixelCount;
    double absDevSum = 0;
    int detailPixels = 0;
    for (int i = 0; i < pixelCount; i++) {
      final diff = (lumas[i] - mean).abs();
      absDevSum += diff;
      if (diff >= 16.0) {
        detailPixels++;
      }
    }

    final mad = absDevSum / pixelCount;
    final detailRatio = detailPixels / pixelCount;
    return mad >= 9.0 && detailRatio >= 0.08;
  }

  static Future<bool> isValidJpeg(Uint8List jpegBytes) async {
    if (jpegBytes.length < minJpegBytes) return false;

    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        jpegBytes,
        targetWidth: 32,
        targetHeight: 18,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return false;
      return hasVisualDetail(data.buffer.asUint8List());
    } catch (_) {
      return false;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }
}
