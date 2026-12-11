import 'dart:convert';
import 'dart:typed_data';
import 'icam365_crypto.dart';

class DecryptedSctpMessage {
  final int sid;
  final int ssn;
  final int ppid;
  final Uint8List payload;

  const DecryptedSctpMessage({
    required this.sid,
    required this.ssn,
    required this.ppid,
    required this.payload,
  });
}

class _RxChunk {
  final int flags;
  final int sid;
  final int ssn;
  final int ppid;
  final Uint8List payload;

  const _RxChunk({
    required this.flags,
    required this.sid,
    required this.ssn,
    required this.ppid,
    required this.payload,
  });
}

class TangeSctpEngine {
  static const int sctpPort = 5000;
  static const int verificationTag = 1000;
  static const int ppidDcep = 50;
  static const int ppidData = 53;
  static const int maxFragmentBytes = 1172;

  // AVAPI Control Commands (sid=0)
  static const int cmdAuthReq = 0x8002;
  static const int cmdAuthResp = 0x8003;
  static const int cmdStartVideo = 0x01FF;
  static const int cmdStopVideo = 0x02FF;
  static const int cmdStartAudio = 0x0300;
  static const int cmdStopAudio = 0x0301;
  static const int cmdSetQuality = 0x0320;
  static const int cmdSetQualityResp = 0x0321;
  static const int cmdPtz = 0x1001;

  // Media SIDs & Codec IDs
  static const int sidControl = 0;
  static const int sidVideo = 2;
  static const int sidAudio = 4;
  static const int codecH265 = 0x0050;
  static const int codecH264 = 0x004E;
  static const int codecPcma = 0x008A;

  int _txTsn;
  final Map<int, int> _txSsnBySid = <int, int>{};
  int _cumTsnIn;
  final Map<int, _RxChunk> _rxReorder = <int, _RxChunk>{};
  final Map<int, BytesBuilder> _partialBySid = <int, BytesBuilder>{};
  final List<int> _dupTsns = <int>[];

  TangeSctpEngine({
    int initialTxTsn = 1000,
    int initialRxCumTsn = 999,
  })  : _txTsn = initialTxTsn,
        _cumTsnIn = initialRxCumTsn;

  int get cumulativeTsnIn => _cumTsnIn;

  static bool isSctpPacket(Uint8List data) {
    return data.length >= 12 &&
        data[0] == 0x13 &&
        data[1] == 0x88 &&
        data[2] == 0x13 &&
        data[3] == 0x88 &&
        data[4] == 0x00 &&
        data[5] == 0x00 &&
        data[6] == 0x03 &&
        data[7] == 0xE8;
  }

  static Uint8List buildSctpPacket(List<Uint8List> chunks) {
    final body = BytesBuilder(copy: false);
    for (final c in chunks) {
      body.add(c);
    }
    final bodyBytes = body.takeBytes();
    final packet = Uint8List(12 + bodyBytes.length);
    final bd = ByteData.sublistView(packet);
    bd.setUint16(0, sctpPort, Endian.big);
    bd.setUint16(2, sctpPort, Endian.big);
    bd.setUint32(4, verificationTag, Endian.big);
    bd.setUint32(8, 0, Endian.little);
    packet.setRange(12, packet.length, bodyBytes);

    final csum = Icam365Crypto.crc32c(packet);
    bd.setUint32(8, csum, Endian.little);
    return packet;
  }

  static Uint8List buildSackChunk(
    int cumTsn, {
    List<(int, int)> gapAckBlocks = const [],
    List<int> duplicateTsns = const [],
    int advertisedRwnd = 262144,
  }) {
    final chunkLen = 16 + gapAckBlocks.length * 4 + duplicateTsns.length * 4;
    final chunk = Uint8List(chunkLen);
    final bd = ByteData.sublistView(chunk);
    chunk[0] = 3; // SACK
    chunk[1] = 0;
    bd.setUint16(2, chunkLen, Endian.big);
    bd.setUint32(4, cumTsn, Endian.big);
    bd.setUint32(8, advertisedRwnd, Endian.big);
    bd.setUint16(12, gapAckBlocks.length, Endian.big);
    bd.setUint16(14, duplicateTsns.length, Endian.big);
    int off = 16;
    for (final (start, end) in gapAckBlocks) {
      bd.setUint16(off, start & 0xFFFF, Endian.big);
      bd.setUint16(off + 2, end & 0xFFFF, Endian.big);
      off += 4;
    }
    for (final dup in duplicateTsns) {
      bd.setUint32(off, dup & 0xFFFFFFFF, Endian.big);
      off += 4;
    }
    return chunk;
  }

  List<(int, int)> _computeGapAckBlocks() {
    if (_rxReorder.isEmpty) return const [];
    final diffs = <int>[];
    for (final tsn in _rxReorder.keys) {
      final d = tsn - _cumTsnIn;
      if (d >= 1 && d <= 0xFFFF) {
        diffs.add(d);
      }
    }
    if (diffs.isEmpty) return const [];
    diffs.sort();

    final blocks = <(int, int)>[];
    int start = diffs[0];
    int end = diffs[0];
    for (int i = 1; i < diffs.length; i++) {
      final d = diffs[i];
      if (d == end + 1) {
        end = d;
      } else {
        blocks.add((start, end));
        if (blocks.length >= 32) break;
        start = d;
        end = d;
      }
    }
    if (blocks.length < 32) {
      blocks.add((start, end));
    }
    return blocks;
  }

  Uint8List buildSackPacket({int advertisedRwnd = 262144}) {
    final gaps = _computeGapAckBlocks();
    final dups = _dupTsns.isEmpty
        ? const <int>[]
        : List<int>.from(_dupTsns.take(16));
    _dupTsns.clear();
    return buildSctpPacket([
      buildSackChunk(
        _cumTsnIn,
        gapAckBlocks: gaps,
        duplicateTsns: dups,
        advertisedRwnd: advertisedRwnd,
      ),
    ]);
  }

  List<Uint8List> buildDcepOpenPackets({int channelCount = 7}) {
    final packets = <Uint8List>[];
    for (int sid = 0; sid < channelCount; sid++) {
      final dcep = Uint8List.fromList([
        0x03, 0x00, 0x00, 0x00, // DATA_CHANNEL_OPEN
        0x00, 0x00, 0x00, 0x00, // reliable
        0x00, 0x01, // label length = 1
        0x00, 0x00, // protocol length = 0
        0x30 + sid, // '0'..'6'
      ]);
      final tsn = _txTsn++;
      final chunk = _encodeDataChunk(
        tsn: tsn,
        sid: sid,
        ssn: 0,
        ppid: ppidDcep,
        flags: 0x03,
        payload: dcep,
      );
      _txSsnBySid[sid] = 1;
      packets.add(buildSctpPacket([chunk]));
    }
    return packets;
  }

  List<Uint8List> buildEncryptedCommandPackets(
    int cmd,
    Uint8List payload,
    Uint8List key16, {
    int sid = sidControl,
  }) {
    final plain = Uint8List(8 + payload.length);
    final bd = ByteData.sublistView(plain);
    bd.setUint32(0, cmd, Endian.little);
    bd.setUint32(4, payload.length, Endian.little);
    plain.setRange(8, plain.length, payload);

    final encrypted = Icam365Crypto.encryptSctpPayload(plain, key16);
    final ssn = _txSsnBySid[sid] ?? 1;
    _txSsnBySid[sid] = ssn + 1;

    final packets = <Uint8List>[];
    for (int off = 0; off < encrypted.length; off += maxFragmentBytes) {
      final end = (off + maxFragmentBytes) < encrypted.length
          ? (off + maxFragmentBytes)
          : encrypted.length;
      final isBegin = off == 0;
      final isEnd = end == encrypted.length;
      final flags = (isBegin ? 0x02 : 0) | (isEnd ? 0x01 : 0);
      final chunk = _encodeDataChunk(
        tsn: _txTsn++,
        sid: sid,
        ssn: ssn,
        ppid: ppidData,
        flags: flags,
        payload: Uint8List.sublistView(encrypted, off, end),
      );
      packets.add(buildSctpPacket([chunk]));
    }
    return packets;
  }

  List<Uint8List> buildAuthPackets(String devicePassword, Uint8List key16) {
    final payload = Uint8List(60); // 8 zero bytes + 52-byte password field
    final pwdBytes = ascii.encode(devicePassword);
    final copyLen = pwdBytes.length < 52 ? pwdBytes.length : 52;
    payload.setRange(8, 8 + copyLen, pwdBytes);
    return buildEncryptedCommandPackets(cmdAuthReq, payload, key16);
  }

  List<Uint8List> buildStartVideoPackets(Uint8List key16) {
    return buildEncryptedCommandPackets(
      cmdStartVideo,
      Uint8List.fromList([2, 0, 0, 0, 0, 0, 0, 0]),
      key16,
    );
  }

  List<Uint8List> buildStopVideoPackets(Uint8List key16) {
    return buildEncryptedCommandPackets(
      cmdStopVideo,
      Uint8List.fromList([2, 0, 0, 0, 0, 0, 0, 0]),
      key16,
    );
  }

  List<Uint8List> buildStartAudioPackets(Uint8List key16) {
    return buildEncryptedCommandPackets(
      cmdStartAudio,
      Uint8List.fromList([1, 0, 0, 0, 0, 0, 0, 0]),
      key16,
    );
  }

  List<Uint8List> buildStopAudioPackets(Uint8List key16) {
    return buildEncryptedCommandPackets(
      cmdStopAudio,
      Uint8List.fromList([1, 0, 0, 0, 0, 0, 0, 0]),
      key16,
    );
  }

  List<Uint8List> buildSetQualityPackets(bool hd, Uint8List key16) {
    return buildEncryptedCommandPackets(
      cmdSetQuality,
      Uint8List.fromList([0, 0, 0, 0, hd ? 1 : 5, 0, 0, 0]),
      key16,
    );
  }

  List<Uint8List> buildPtzPackets(int ptzCommandCode, Uint8List key16,
      {int speed = 4}) {
    return buildEncryptedCommandPackets(
      cmdPtz,
      Uint8List.fromList([ptzCommandCode & 0xFF, speed & 0xFF, 0, 0, 0, 0, 0, 0]),
      key16,
    );
  }

  static Uint8List _encodeDataChunk({
    required int tsn,
    required int sid,
    required int ssn,
    required int ppid,
    required int flags,
    required Uint8List payload,
  }) {
    final clen = 16 + payload.length;
    final pad = (4 - (clen % 4)) % 4;
    final out = Uint8List(clen + pad);
    final bd = ByteData.sublistView(out);
    out[0] = 0; // DATA chunk
    out[1] = flags & 0xFF;
    bd.setUint16(2, clen, Endian.big);
    bd.setUint32(4, tsn, Endian.big);
    bd.setUint16(8, sid, Endian.big);
    bd.setUint16(10, ssn, Endian.big);
    bd.setUint32(12, ppid, Endian.big);
    out.setRange(16, 16 + payload.length, payload);
    return out;
  }

  /// Mem-parse 1 paket SCTP, menyusun ulang urutan TSN & fragmentasi,
  /// membalas HEARTBEAT -> HEARTBEAT-ACK, lalu mendekripsi PPID=53.
  ({
    List<DecryptedSctpMessage> messages,
    bool receivedData,
    List<Uint8List> controlResponses,
  }) ingestPacket(
    Uint8List packet,
    Uint8List key16,
  ) {
    final messages = <DecryptedSctpMessage>[];
    final controlResponses = <Uint8List>[];
    bool receivedData = false;
    if (!isSctpPacket(packet)) {
      return (
        messages: messages,
        receivedData: false,
        controlResponses: controlResponses,
      );
    }

    int pos = 12;
    final bd = ByteData.sublistView(packet);
    while (pos + 4 <= packet.length) {
      final chunkType = packet[pos];
      final chunkFlags = packet[pos + 1];
      final chunkLen = bd.getUint16(pos + 2, Endian.big);
      if (chunkLen < 4 || pos + chunkLen > packet.length) break;

      if (chunkType == 0 && chunkLen >= 16) {
        receivedData = true;
        final tsn = bd.getUint32(pos + 4, Endian.big);
        final sid = bd.getUint16(pos + 8, Endian.big);
        final ssn = bd.getUint16(pos + 10, Endian.big);
        final ppid = bd.getUint32(pos + 12, Endian.big);
        final payload = Uint8List.fromList(
          packet.sublist(pos + 16, pos + chunkLen),
        );

        if (tsn > _cumTsnIn && !_rxReorder.containsKey(tsn)) {
          _rxReorder[tsn] = _RxChunk(
            flags: chunkFlags,
            sid: sid,
            ssn: ssn,
            ppid: ppid,
            payload: payload,
          );
        } else if (tsn <= _cumTsnIn || _rxReorder.containsKey(tsn)) {
          if (_dupTsns.length < 16) {
            _dupTsns.add(tsn);
          }
        }
      } else if (chunkType == 4) {
        // HEARTBEAT -> HEARTBEAT-ACK (chunkType=5) dengan payload persis sama.
        final pad = (4 - (chunkLen % 4)) % 4;
        final ackChunk = Uint8List(chunkLen + pad);
        ackChunk[0] = 5;
        ackChunk[1] = chunkFlags;
        ackChunk.setRange(2, chunkLen, packet, pos + 2);
        controlResponses.add(buildSctpPacket([ackChunk]));
      }
      pos += (chunkLen + 3) & ~3;
    }

    // Jika terjadi packet loss berat berkepanjangan pada UDP (> 512 paket tertinggal), pulihkan jendela TSN.
    if (_rxReorder.length > 512) {
      final sorted = _rxReorder.keys.toList()..sort();
      final skipTo = sorted[sorted.length - 256];
      _rxReorder.removeWhere((k, _) => k < skipTo);
      _cumTsnIn = skipTo - 1;
      _partialBySid.clear();
    }

    while (_rxReorder.containsKey(_cumTsnIn + 1)) {
      _cumTsnIn++;
      final chunk = _rxReorder.remove(_cumTsnIn)!;
      if (chunk.ppid != ppidData) continue;

      final isBegin = (chunk.flags & 0x02) != 0;
      final isEnd = (chunk.flags & 0x01) != 0;

      Uint8List? fullCipher;
      if (isBegin && isEnd) {
        _partialBySid.remove(chunk.sid);
        fullCipher = chunk.payload;
      } else {
        if (isBegin) {
          _partialBySid[chunk.sid] = BytesBuilder(copy: false)
            ..add(chunk.payload);
        } else {
          _partialBySid[chunk.sid]?.add(chunk.payload);
        }
        if (isEnd && _partialBySid.containsKey(chunk.sid)) {
          fullCipher = _partialBySid.remove(chunk.sid)!.takeBytes();
        }
      }

      if (fullCipher != null) {
        final plain = Icam365Crypto.decryptSctpPayload(fullCipher, key16);
        messages.add(
          DecryptedSctpMessage(
            sid: chunk.sid,
            ssn: chunk.ssn,
            ppid: chunk.ppid,
            payload: plain,
          ),
        );
      }
    }

    return (
      messages: messages,
      receivedData: receivedData,
      controlResponses: controlResponses,
    );
  }
}
