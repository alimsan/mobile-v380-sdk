import 'dart:typed_data';

class V380AudioCodec {
  static const List<int> _imaIndexTable = [
    -1, -1, -1, -1, 2, 4, 6, 8,
    -1, -1, -1, -1, 2, 4, 6, 8,
  ];

  static const List<int> _imaStepTable = [
    7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31,
    34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143,
    157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658,
    724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024,
    3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899,
    15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
  ];

  static const List<int> _alawSegEnd = [
    0x1F, 0x3F, 0x7F, 0xFF, 0x1FF, 0x3FF, 0x7FF, 0xFFF,
  ];

  /// Decodes a 256-byte V380 IMA-ADPCM block (4-byte header + 252 packed
  /// nibble bytes = 505 samples) to ITU-T G.711 A-law (PCMA, 8kHz).
  static Uint8List decodeImaAdpcmBlockToAlaw(Uint8List block) {
    if (block.length < 4) return Uint8List(0);
    final sampleCount = 1 + (block.length - 4) * 2;
    final out = Uint8List(sampleCount);

    int rawPred = block[0] | (block[1] << 8);
    if (rawPred >= 0x8000) rawPred -= 0x10000;
    int predicted = rawPred.clamp(-32767, 32767);
    int index = block[2].clamp(0, 88);
    int step = _imaStepTable[index];

    out[0] = linearToAlaw(predicted);
    int outPos = 1;

    for (int i = 4; i < block.length; i++) {
      final b = block[i];
      final first = b & 0x0F;
      final second = (b >> 4) & 0x0F;

      var res = _decodeNibble(first, predicted, index, step);
      predicted = res.predicted;
      index = res.index;
      step = res.step;
      out[outPos++] = linearToAlaw(predicted);

      res = _decodeNibble(second, predicted, index, step);
      predicted = res.predicted;
      index = res.index;
      step = res.step;
      out[outPos++] = linearToAlaw(predicted);
    }

    return out;
  }

  static ({int predicted, int index, int step}) _decodeNibble(
    int nibble,
    int predicted,
    int index,
    int step,
  ) {
    int diff = step >> 3;
    if ((nibble & 4) != 0) diff += step;
    if ((nibble & 2) != 0) diff += step >> 1;
    if ((nibble & 1) != 0) diff += step >> 2;

    final nextPred = ((nibble & 8) != 0 ? predicted - diff : predicted + diff)
        .clamp(-32767, 32767);
    final nextIndex = (index + _imaIndexTable[nibble]).clamp(0, 88);
    final nextStep = _imaStepTable[nextIndex];
    return (predicted: nextPred, index: nextIndex, step: nextStep);
  }

  static int linearToAlaw(int pcmVal) {
    int val = pcmVal >> 3;
    final int mask;
    if (val >= 0) {
      mask = 0xD5;
    } else {
      mask = 0x55;
      val = -val - 1;
    }

    int seg = 0;
    while (seg < _alawSegEnd.length && val > _alawSegEnd[seg]) {
      seg++;
    }

    if (seg >= 8) {
      return 0x7F ^ mask;
    }

    int aval = seg << 4;
    aval |= seg < 2 ? (val >> 1) & 0x0F : (val >> seg) & 0x0F;
    return aval ^ mask;
  }
}

/// Stateful encoder producing 256-byte V380 8 kHz mono IMA-ADPCM blocks
/// from 505 16-bit linear PCM samples.
class V380ImaAdpcmEncoder {
  static const int samplesPerBlock = 505;
  static const int blockByteLength = 256;

  int _stepIndex = 0;

  int get stepIndex => _stepIndex;

  void reset() {
    _stepIndex = 0;
  }

  Uint8List encodeBlock(Int16List samples) {
    if (samples.length != samplesPerBlock) {
      throw ArgumentError.value(
        samples.length,
        'samples.length',
        'Expected $samplesPerBlock samples per block',
      );
    }

    final out = Uint8List(blockByteLength);
    final first = samples[0];
    out[0] = first & 0xFF;
    out[1] = (first >> 8) & 0xFF;
    out[2] = _stepIndex;
    out[3] = 0;

    int predictor = first;
    for (int i = 1; i < samplesPerBlock; i++) {
      final step = V380AudioCodec._imaStepTable[_stepIndex];
      int diff = samples[i] - predictor;
      int code = 0;
      if (diff < 0) {
        code = 8;
        diff = -diff;
      }

      int delta = step >> 3;
      if (diff >= step) {
        code |= 4;
        diff -= step;
        delta += step;
      }
      if (diff >= (step >> 1)) {
        code |= 2;
        diff -= (step >> 1);
        delta += (step >> 1);
      }
      if (diff >= (step >> 2)) {
        code |= 1;
        delta += (step >> 2);
      }

      predictor = (predictor + ((code & 8) != 0 ? -delta : delta))
          .clamp(-32768, 32767);
      _stepIndex =
          (_stepIndex + V380AudioCodec._imaIndexTable[code]).clamp(0, 88);

      final byteIdx = 4 + ((i - 1) >> 1);
      if ((i & 1) == 1) {
        out[byteIdx] = code;
      } else {
        out[byteIdx] |= code << 4;
      }
    }

    return out;
  }
}
