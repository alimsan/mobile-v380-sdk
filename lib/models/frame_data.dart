import 'dart:typed_data';

enum VideoCodec { unknown, h264, h265 }

class FrameData {
  final int rawType;
  final int frameId;
  final int frameType;
  final int frameRate;
  final int timestamp;
  final VideoCodec codec;
  final Uint8List payload;

  const FrameData({
    required this.rawType,
    required this.frameId,
    required this.frameType,
    required this.frameRate,
    required this.timestamp,
    required this.codec,
    required this.payload,
  });

  bool get isKeyframe {
    if (payload.length < 5) return rawType == 0x00;

    final offset = payload[2] == 1 ? 3 : 4;
    if (payload.length <= offset) return rawType == 0x00;

    final nalHeader = payload[offset];
    switch (codec) {
      case VideoCodec.h264:
        final nalType = nalHeader & 0x1F;
        return nalType == 5 || nalType == 7 || nalType == 8 || rawType == 0x00;
      case VideoCodec.h265:
        final nalType = (nalHeader >> 1) & 0x3F;
        return nalType == 19 ||
            nalType == 20 ||
            nalType == 32 ||
            nalType == 33 ||
            nalType == 34 ||
            rawType == 0x00;
      case VideoCodec.unknown:
        return rawType == 0x00;
    }
  }
}
