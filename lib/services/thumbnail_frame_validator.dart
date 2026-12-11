import 'dart:typed_data';
import 'dart:ui' as ui;

enum FrameVisualStatus { validDetail, flatGrey, flatDarkOrUniform, invalid }

class ThumbnailFrameValidator {
  static const int minJpegBytes = 1500;

  static FrameVisualStatus classifyRgba(Uint8List rgba) {
    final pixelCount = rgba.length ~/ 4;
    if (pixelCount <= 0) return FrameVisualStatus.invalid;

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
    if (maxLuma >= 24 &&
        (maxLuma - minLuma) >= 28 &&
        mad >= 9.0 &&
        detailRatio >= 0.08) {
      return FrameVisualStatus.validDetail;
    }

    if (minLuma >= 100 &&
        maxLuma <= 156 &&
        (maxLuma - minLuma) <= 24 &&
        mad < 9.0) {
      return FrameVisualStatus.flatGrey;
    }

    return FrameVisualStatus.flatDarkOrUniform;
  }

  static bool hasVisualDetail(Uint8List rgba) {
    return classifyRgba(rgba) == FrameVisualStatus.validDetail;
  }

  static Future<FrameVisualStatus> classifyJpeg(Uint8List? jpegBytes) async {
    if (jpegBytes == null || jpegBytes.length < minJpegBytes) {
      return FrameVisualStatus.invalid;
    }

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
      if (data == null) return FrameVisualStatus.invalid;
      return classifyRgba(data.buffer.asUint8List());
    } catch (_) {
      return FrameVisualStatus.invalid;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  static Future<bool> isValidJpeg(Uint8List jpegBytes) async {
    return await classifyJpeg(jpegBytes) == FrameVisualStatus.validDetail;
  }
}
