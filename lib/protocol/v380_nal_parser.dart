import 'dart:typed_data';
import '../models/frame_data.dart';
import 'v380_crypto.dart';

class NalUnit {
  final int nalType;
  final Uint8List bytes;

  const NalUnit({required this.nalType, required this.bytes});
}

class V380NalParser {
  static const List<int> _candidateOffsets = [16, 0, 4, 8, 12, 20];

  static Uint8List? tryExtractVideoPayload(
    Uint8List full, {
    required bool needDecrypt,
    required int communicationVersion,
    required Uint8List aesKey,
  }) {
    int bestScore = -0x7FFFFFFF;
    Uint8List? bestPayload;

    for (final offset in _candidateOffsets) {
      if (full.length <= offset) continue;
      final direct = Uint8List.sublistView(full, offset);

      if (needDecrypt && direct.length >= 16) {
        final decrypted = Uint8List.fromList(direct);
        if (communicationVersion == 21) {
          V380Crypto.decryptMediaPre2k(decrypted, aesKey, mode: 1);
        } else {
          V380Crypto.decryptVideoFrame(decrypted, aesKey);
        }
        final normDec = _tryNormalizeVideoPayload(decrypted);
        if (normDec != null) {
          final score = _scoreVideoPayload(normDec);
          if (score > bestScore) {
            bestScore = score;
            bestPayload = normDec;
            if (offset == 16 && score >= 15) return bestPayload;
          }
        }
      }

      final normDirect = _tryNormalizeVideoPayload(direct);
      if (normDirect != null) {
        final score = _scoreVideoPayload(normDirect);
        if (score > bestScore) {
          bestScore = score;
          bestPayload = normDirect;
          if (offset == 16 && score >= 15) return bestPayload;
        }
      }
    }

    return bestPayload;
  }

  static Uint8List? _tryNormalizeVideoPayload(Uint8List payload) {
    final start = _findVideoStartCode(payload);
    if (start < 0) return null;

    if (payload[start] == 0 &&
        payload[start + 1] == 0 &&
        payload[start + 2] == 1) {
      final out = Uint8List(payload.length - start + 1);
      out[0] = 0;
      out.setRange(1, out.length, payload, start);
      return out;
    }

    return Uint8List.fromList(Uint8List.sublistView(payload, start));
  }

  static int _findVideoStartCode(Uint8List payload) {
    final maxLimit = payload.length - 4;
    final limit = maxLimit < 128 ? maxLimit : 128;
    for (int i = 0; i <= limit; i++) {
      if (payload[i] == 0 &&
          payload[i + 1] == 0 &&
          payload[i + 2] == 0 &&
          payload[i + 3] == 1) {
        if (_isLikelyNalHeader(payload, i + 4)) return i;
      }
      if (payload[i] == 0 && payload[i + 1] == 0 && payload[i + 2] == 1) {
        if (_isLikelyNalHeader(payload, i + 3)) return i;
      }
    }
    return -1;
  }

  static int _scoreVideoPayload(Uint8List payload) {
    int score = 0;
    int nalCount = 0;
    int parameterSetCount = 0;
    int idrCount = 0;

    int i = 0;
    while (i < payload.length - 4 && nalCount < 12) {
      final sc = findNextStartCode(payload, i);
      if (sc < 0) break;

      final scLen = payload[sc + 2] == 1 ? 3 : 4;
      final nalStart = sc + scLen;
      if (!_isLikelyNalHeader(payload, nalStart)) {
        i = sc + 1;
        score -= 20;
        continue;
      }

      nalCount++;
      final b0 = payload[nalStart];
      final b1 = nalStart + 1 < payload.length ? payload[nalStart + 1] : 0;
      final h264Type = b0 & 0x1F;
      final h265Type = (b0 >> 1) & 0x3F;

      if (_isStrongH265ParamOrIdr(b0, b1)) {
        if (h265Type == 32 || h265Type == 33 || h265Type == 34) {
          parameterSetCount++;
          score += 55;
        } else {
          idrCount++;
          score += 35;
        }
      } else if ((b0 & 0x80) == 0 && (h264Type == 7 || h264Type == 8)) {
        parameterSetCount++;
        score += 50;
      } else if ((b0 & 0x80) == 0 && h264Type == 5) {
        idrCount++;
        score += 30;
      }

      score += 10;
      i = nalStart + 1;
    }

    if (nalCount == 0) return -0x7FFFFFFF;
    score += nalCount * 5;
    score += parameterSetCount * 40;
    score += idrCount * 20;
    return score;
  }

  static bool _isStrongH265ParamOrIdr(int b0, int b1) {
    if ((b0 & 0x80) != 0) return false;
    final h265Type = (b0 >> 1) & 0x3F;
    final layerAndTidValid = (b1 & 0x07) >= 1;
    if (!layerAndTidValid) return false;
    return h265Type == 32 ||
        h265Type == 33 ||
        h265Type == 34 ||
        h265Type == 19 ||
        h265Type == 20;
  }

  static bool _isLikelyNalHeader(Uint8List payload, int index) {
    if (index >= payload.length) return false;
    final nalHeader = payload[index];
    if ((nalHeader & 0x80) != 0) return false;
    final h264NalType = nalHeader & 0x1F;
    if (h264NalType > 0 && h264NalType < 24) return true;
    final h265NalType = (nalHeader >> 1) & 0x3F;
    return h265NalType > 0 && h265NalType < 48;
  }

  static int findNextStartCode(Uint8List data, int from) {
    for (int i = from; i + 3 < data.length; i++) {
      if (data[i] == 0 && data[i + 1] == 0) {
        if (data[i + 2] == 1) return i;
        if (data[i + 2] == 0 && data[i + 3] == 1) return i;
      }
    }
    return -1;
  }

  /// Detects H.264 vs H.265 without colliding on single-byte NAL headers
  /// (for example H.265 SPS 0x42 has (b0 & 0x1F) == 2 and IDR 0x26 has 6).
  static VideoCodec detectVideoCodec(
    Uint8List payload, {
    VideoCodec currentCodec = VideoCodec.unknown,
  }) {
    if (payload.length < 5) return currentCodec;
    if (currentCodec != VideoCodec.unknown) return currentCodec;

    int h265Score = 0;
    int h264Score = 0;
    int i = 0;

    while (i < payload.length) {
      final sc = findNextStartCode(payload, i);
      if (sc < 0) break;
      final scLen = (sc + 3 < payload.length && payload[sc + 2] == 1) ? 3 : 4;
      final nalStart = sc + scLen;
      if (nalStart >= payload.length) break;

      final b0 = payload[nalStart];
      final b1 = nalStart + 1 < payload.length ? payload[nalStart + 1] : 0;

      if ((b0 & 0x80) == 0) {
        final h265Type = (b0 >> 1) & 0x3F;
        final h264Type = b0 & 0x1F;
        final tid = b1 & 0x07;

        // Strong H.265 signatures (VPS=32, SPS=33, PPS=34, IDR_W_RADL=19, IDR_N_LP=20)
        if (tid >= 1 && (b1 & 0xF8) == 0) {
          if (h265Type == 32) h265Score += 100; // 0x40 0x01
          if (h265Type == 33) h265Score += 60;  // 0x42 0x01
          if (h265Type == 34) h265Score += 60;  // 0x44 0x01
          if (h265Type == 19 || h265Type == 20) h265Score += 45; // 0x26/0x28 0x01
        }

        // Strong H.264 signatures (SPS=7, PPS=8, IDR=5 with nal_ref_idc > 0)
        final nalRefIdc = (b0 >> 5) & 0x03;
        if (nalRefIdc > 0 && h264Type == 7) h264Score += 90; // e.g. 0x67 / 0x27
        if (nalRefIdc > 0 && h264Type == 8) h264Score += 60; // e.g. 0x68 / 0x28
        if (nalRefIdc > 0 && h264Type == 5) h264Score += 50; // e.g. 0x65
      }

      final next = findNextStartCode(payload, nalStart);
      if (next < 0) break;
      i = next;
    }

    if (h265Score > h264Score && h265Score >= 45) return VideoCodec.h265;
    if (h264Score > h265Score && h264Score >= 50) return VideoCodec.h264;

    // Fallback single-NAL heuristic if no parameter sets yet
    final offset = payload[2] == 1 ? 3 : 4;
    if (payload.length <= offset) return VideoCodec.unknown;
    final b0 = payload[offset];
    final b1 = offset + 1 < payload.length ? payload[offset + 1] : 0;
    final h265Type = (b0 >> 1) & 0x3F;
    if ((b1 & 0xF8) == 0 && (b1 & 0x07) >= 1 && h265Type > 0 && h265Type < 48) {
      if (h265Type == 1 || h265Type == 19 || h265Type == 20 || h265Type >= 32) {
        return VideoCodec.h265;
      }
    }
    final h264Type = b0 & 0x1F;
    if (h264Type > 0 && h264Type < 24) return VideoCodec.h264;
    return VideoCodec.unknown;
  }

  static List<NalUnit> parseNals(Uint8List data, VideoCodec codec) {
    final result = <NalUnit>[];
    int i = 0;
    final len = data.length;
    while (i < len) {
      final sc = findNextStartCode(data, i);
      if (sc < 0) break;

      final scLen = (sc + 3 < len && data[sc + 2] == 1) ? 3 : 4;
      final nalStart = sc + scLen;
      if (nalStart >= len) break;

      final next = findNextStartCode(data, nalStart);
      final nalEnd = next < 0 ? len : next;
      final nalType = codec == VideoCodec.h265
          ? (data[nalStart] >> 1) & 0x3F
          : data[nalStart] & 0x1F;

      result.add(
        NalUnit(
          nalType: nalType,
          bytes: Uint8List.fromList(Uint8List.sublistView(data, nalStart, nalEnd)),
        ),
      );
      i = nalEnd;
    }
    return result;
  }

  static bool isKeyVideoFrame(
    int rawType,
    int frameType,
    Uint8List payload,
    VideoCodec codec,
  ) {
    if (rawType == 0x00) return true;
    final nalOffset =
        payload.length >= 4 && payload[2] == 0 && payload[3] == 1 ? 4 : 3;
    if (payload.length <= nalOffset) return false;

    final nalHeader = payload[nalOffset];
    if (codec == VideoCodec.h265) {
      final h265Type = (nalHeader >> 1) & 0x3F;
      if (h265Type == 19 ||
          h265Type == 20 ||
          h265Type == 32 ||
          h265Type == 33 ||
          h265Type == 34) {
        return true;
      }
    } else {
      final h264Type = nalHeader & 0x1F;
      if (h264Type == 5 || h264Type == 7 || h264Type == 8) return true;
    }
    return frameType == 0;
  }

  static bool hasIdrSlice(Uint8List payload, VideoCodec codec) {
    final nals = parseNals(payload, codec);
    for (final nal in nals) {
      if (codec == VideoCodec.h265) {
        if (nal.nalType == 19 || nal.nalType == 20 || nal.nalType == 21) {
          return true;
        }
      } else {
        if (nal.nalType == 5) {
          return true;
        }
      }
    }
    return false;
  }

  static bool hasParameterSets(Uint8List payload, VideoCodec codec) {
    final nals = parseNals(payload, codec);
    if (codec == VideoCodec.h265) {
      bool hasVps = false;
      bool hasSps = false;
      bool hasPps = false;
      for (final nal in nals) {
        if (nal.nalType == 32) hasVps = true;
        if (nal.nalType == 33) hasSps = true;
        if (nal.nalType == 34) hasPps = true;
      }
      return hasVps && hasSps && hasPps;
    } else {
      bool hasSps = false;
      bool hasPps = false;
      for (final nal in nals) {
        if (nal.nalType == 7) hasSps = true;
        if (nal.nalType == 8) hasPps = true;
      }
      return hasSps && hasPps;
    }
  }
}
