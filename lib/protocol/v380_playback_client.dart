import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../models/camera_config.dart';
import '../models/recording_item.dart';
import '../models/stream_status.dart';
import 'byte_utils.dart';
import 'v380_client.dart';
import 'v380_cloud_dispatch.dart';
import 'v380_crypto.dart';

class V380PlaybackEndpoint {
  final String ip;
  final int port;
  final int deviceVersion;
  final int authTicket;
  final int sessionId;
  final bool useCloudRelay;
  final ActiveRoute activeRoute;

  const V380PlaybackEndpoint({
    required this.ip,
    required this.port,
    required this.deviceVersion,
    required this.authTicket,
    required this.sessionId,
    required this.useCloudRelay,
    required this.activeRoute,
  });
}

class V380PlaybackFrame {
  final int frameId;
  final int mediaType;
  final int width;
  final int height;
  final int timestampMs;
  final Uint8List payload;

  const V380PlaybackFrame({
    required this.frameId,
    required this.mediaType,
    required this.width,
    required this.height,
    required this.timestampMs,
    required this.payload,
  });

  bool get isVideo => mediaType == 40 || mediaType == 41;
  bool get isKeyframe => mediaType == 40;
  bool get isAudio => mediaType == 22;
}

/// Merakit chunk outer 8-byte (`0x7F`) + inner frame header 22-byte menjadi frame video/audio playback.
class V380PlaybackStreamAssembler {
  final List<int> _outer = <int>[];
  final List<int> _inner = <int>[];
  int _outerReadPos = 0;
  int _innerReadPos = 0;
  int _chunksReceived = 0;
  int _framesParsed = 0;

  int get chunksReceived => _chunksReceived;
  int get framesParsed => _framesParsed;

  List<V380PlaybackFrame> addBytes(Uint8List data) {
    if (data.isEmpty) return const [];
    _outer.addAll(data);

    while (_outer.length - _outerReadPos >= 8) {
      if (_outer[_outerReadPos] != 0x7F) {
        _outerReadPos++;
        continue;
      }
      final chunkType = _outer[_outerReadPos + 1];
      final chunkLen = _readUint32LEList(_outer, _outerReadPos + 4);
      if (chunkType > 0x0F || chunkLen == 0 || chunkLen > 65536) {
        _outerReadPos++;
        continue;
      }
      if (_outer.length - _outerReadPos < 8 + chunkLen) {
        break;
      }

      final start = _outerReadPos + 8;
      final end = start + chunkLen;
      _inner.addAll(_outer.sublist(start, end));
      _outerReadPos = end;
      _chunksReceived++;
    }

    _compact(_outer, (pos) => _outerReadPos = pos, _outerReadPos);

    final out = <V380PlaybackFrame>[];
    while (_inner.length - _innerReadPos >= 22) {
      final frameId = _readUint32LEList(_inner, _innerReadPos);
      final mediaType = _readUint16LEList(_inner, _innerReadPos + 4);
      final width = _readUint16LEList(_inner, _innerReadPos + 6);
      final height = _readUint16LEList(_inner, _innerReadPos + 8);
      final tsMs = _readUint64LEList(_inner, _innerReadPos + 10);
      final payloadLen = _readUint32LEList(_inner, _innerReadPos + 18);

      if (payloadLen > 2 * 1024 * 1024) {
        // Resinkronisasi ringan jika ukuran payload tidak masuk akal.
        _innerReadPos++;
        continue;
      }

      if (_inner.length - _innerReadPos < 22 + payloadLen) {
        break;
      }

      final payStart = _innerReadPos + 22;
      final payEnd = payStart + payloadLen;
      final payload = Uint8List.fromList(_inner.sublist(payStart, payEnd));
      _innerReadPos = payEnd;
      _framesParsed++;

      out.add(
        V380PlaybackFrame(
          frameId: frameId,
          mediaType: mediaType,
          width: width,
          height: height,
          timestampMs: tsMs,
          payload: payload,
        ),
      );
    }

    _compact(_inner, (pos) => _innerReadPos = pos, _innerReadPos);
    return out;
  }

  void reset() {
    _outer.clear();
    _inner.clear();
    _outerReadPos = 0;
    _innerReadPos = 0;
    _chunksReceived = 0;
    _framesParsed = 0;
  }

  static void _compact(List<int> buf, void Function(int) setPos, int pos) {
    if (pos == 0) return;
    if (pos >= buf.length) {
      buf.clear();
      setPos(0);
    } else if (pos > 8192) {
      buf.removeRange(0, pos);
      setPos(0);
    }
  }

  static int _readUint16LEList(List<int> b, int o) {
    return (b[o] | (b[o + 1] << 8)) & 0xFFFF;
  }

  static int _readUint32LEList(List<int> b, int o) {
    return (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) &
        0xFFFFFFFF;
  }

  static int _readUint64LEList(List<int> b, int o) {
    int low = _readUint32LEList(b, o);
    int high = _readUint32LEList(b, o + 4);
    return (high << 32) | low;
  }
}

class V380PlaybackClient {
  static const int maxPagesPerSearch = 30;
  static const int entriesPerPage = 38;

  /// Membaca blok respon protokol berukuran tetap [blockSize] sambil men-skip
  /// paket keepalive Cloud Relay `cmd == 2000` (masing-masing 16 byte).
  static Future<Uint8List?> readCommandBlock(
    BufferedSocketReader reader,
    int blockSize, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (blockSize < 4) return null;
    final deadline = DateTime.now().add(timeout);

    while (true) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return null;

      final head4 = await reader.readExact(4, timeout: remaining);
      if (head4 == null || head4.length < 4) return null;

      final cmd = readUint32LE(head4, 0);
      if (cmd == 2000) {
        final remAfter = deadline.difference(DateTime.now());
        if (remAfter <= Duration.zero) return null;
        final discard = await reader.readExact(12, timeout: remAfter);
        if (discard == null || discard.length < 12) return null;
        continue;
      }

      if (blockSize == 4) return head4;
      final remBody = deadline.difference(DateTime.now());
      if (remBody <= Duration.zero) return null;
      final rest = await reader.readExact(blockSize - 4, timeout: remBody);
      if (rest == null || rest.length < blockSize - 4) return null;

      final out = Uint8List(blockSize);
      out.setRange(0, 4, head4);
      out.setRange(4, blockSize, rest);
      return out;
    }
  }

  static void _writeDateFieldsU16(Uint8List buf, int offset, DateTime dt) {
    writeUint16LE(buf, offset, dt.year);
    writeUint16LE(buf, offset + 2, dt.month);
    writeUint16LE(buf, offset + 4, dt.day);
    writeUint16LE(buf, offset + 6, dt.hour);
    writeUint16LE(buf, offset + 8, dt.minute);
    writeUint16LE(buf, offset + 10, dt.second);
  }

  static void _writeCompactTimestamp(Uint8List buf, int offset, DateTime dt) {
    writeUint16LE(buf, offset, dt.year);
    buf[offset + 2] = dt.month & 0xFF;
    buf[offset + 3] = dt.day & 0xFF;
    buf[offset + 4] = dt.hour & 0xFF;
    buf[offset + 5] = dt.minute & 0xFF;
    buf[offset + 6] = dt.second & 0xFF;
  }

  static Uint8List buildRecordSearchPacket({
    required int deviceId,
    required int port,
    required int authTicket,
    required DateTime start,
    required DateTime end,
    required bool useCloudRelay,
  }) {
    final pkt = Uint8List(256);
    writeUint32LE(pkt, 0, 361);
    if (useCloudRelay) {
      writeUint32LE(pkt, 4, 1072);
      final hostBytes = ascii.encode('$deviceId.nvdvr.net');
      pkt.setRange(8, 8 + (hostBytes.length < 50 ? hostBytes.length : 50), hostBytes);
      writeUint32LE(pkt, 58, port);
      writeUint32LE(pkt, 62, deviceId);
      writeUint32LE(pkt, 66, authTicket);
      _writeDateFieldsU16(pkt, 72, start);
      _writeDateFieldsU16(pkt, 92, end);
    } else {
      writeUint32LE(pkt, 4, deviceId);
      writeUint32LE(pkt, 8, authTicket);
      _writeDateFieldsU16(pkt, 14, start);
      _writeDateFieldsU16(pkt, 34, end);
    }
    return pkt;
  }

  static Uint8List buildRecordPagePacket(int pageIndex) {
    final pkt = Uint8List(32);
    writeUint32LE(pkt, 0, 362);
    writeUint32LE(pkt, 4, pageIndex);
    return pkt;
  }

  static List<RecordingItem> parseRecordListPage(Uint8List resp) {
    if (resp.length < 8 || readUint32LE(resp, 0) != 462) {
      return const [];
    }
    final items = <RecordingItem>[];
    for (int off = 8; off + 13 <= resp.length; off += 13) {
      final fileId = readUint32LE(resp, off);
      if (fileId == 0) break;
      final typeByte = resp[off + 4];
      final recType = switch (typeByte) {
        1 => RecordingType.continuous,
        3 => RecordingType.alarm,
        _ => RecordingType.other,
      };
      final startSec = readUint32LE(resp, off + 5);
      final endSec = readUint32LE(resp, off + 9);
      final startTime = _wallClockFromLocalEpochSec(startSec);
      final endTime = _wallClockFromLocalEpochSec(endSec);
      items.add(
        RecordingItem(
          fileId: fileId,
          recordType: recType,
          startTime: startTime,
          endTime: endTime,
        ),
      );
    }
    return items;
  }

  static DateTime _wallClockFromLocalEpochSec(int sec) {
    final utc = DateTime.fromMillisecondsSinceEpoch(sec * 1000, isUtc: true);
    return DateTime(
      utc.year,
      utc.month,
      utc.day,
      utc.hour,
      utc.minute,
      utc.second,
    );
  }

  static Uint8List buildPlaybackOpenPacket({
    required int deviceId,
    required int port,
    required int authTicket,
    required int fileId,
    required DateTime startTime,
    required bool useCloudRelay,
  }) {
    final pkt = Uint8List(256);
    writeUint32LE(pkt, 0, 363);
    if (useCloudRelay) {
      writeUint32LE(pkt, 4, 1002);
      final hostBytes = ascii.encode('$deviceId.nvdvr.net');
      pkt.setRange(8, 8 + (hostBytes.length < 50 ? hostBytes.length : 50), hostBytes);
      writeUint32LE(pkt, 58, port);
      writeUint32LE(pkt, 62, deviceId);
      writeUint32LE(pkt, 66, authTicket);
      writeUint32LE(pkt, 70, fileId);
      _writeCompactTimestamp(pkt, 74, startTime);
      pkt[81] = 1;
    } else {
      writeUint32LE(pkt, 4, deviceId);
      writeUint32LE(pkt, 8, authTicket);
      writeUint32LE(pkt, 12, fileId);
      _writeCompactTimestamp(pkt, 16, startTime);
      pkt[23] = 1;
    }
    return pkt;
  }

  static ({bool success, int resultCode, int fileId, int width, int height})
      parsePlaybackOpenResponse(Uint8List resp) {
    if (resp.length < 18 || readUint32LE(resp, 0) != 463) {
      return (success: false, resultCode: -1, fileId: 0, width: 0, height: 0);
    }
    final resultCode = readInt32LE(resp, 4);
    final fileId = readUint32LE(resp, 8);
    final width = readUint16LE(resp, 14);
    final height = readUint16LE(resp, 16);
    return (
      success: resultCode == 1000,
      resultCode: resultCode,
      fileId: fileId,
      width: width,
      height: height,
    );
  }

  static Uint8List buildPlaybackControlPacket({
    required int action, // 1 = start, 2 = flow-control ack
    required int fileId,
    DateTime? startTime,
    int window = 200,
    int framesReceived = 0,
    int chunksReceived = 0,
  }) {
    final pkt = Uint8List(32);
    writeUint32LE(pkt, 0, 364);
    writeUint16LE(pkt, 4, action);
    writeUint16LE(pkt, 6, window);
    writeUint32LE(pkt, 8, framesReceived);
    writeUint32LE(pkt, 12, fileId);
    if (action == 1 && startTime != null) {
      _writeCompactTimestamp(pkt, 16, startTime);
    }
    if (action == 2) {
      writeUint32LE(pkt, 23, chunksReceived);
    }
    return pkt;
  }

  static Uint8List buildPlaybackStopPacket() {
    final pkt = Uint8List(16);
    writeUint32LE(pkt, 0, 1008);
    return pkt;
  }

  static Uint8List buildDeviceInfoPacket({
    required int deviceId,
    required int port,
    required int authTicket,
    required String username,
    required String password,
    required bool useCloudRelay,
  }) {
    final pkt = Uint8List(256);
    writeUint32LE(pkt, 0, 365);
    if (useCloudRelay) {
      writeUint32LE(pkt, 4, 1072);
      final hostBytes = ascii.encode('$deviceId.nvdvr.net');
      pkt.setRange(8, 8 + (hostBytes.length < 50 ? hostBytes.length : 50), hostBytes);
      writeUint32LE(pkt, 58, port);

      final userBytes = ascii.encode(username);
      pkt.setRange(62, 62 + (userBytes.length < 32 ? userBytes.length : 32), userBytes);

      final taggedPw = V380Crypto.generateTaggedPassword(password);
      final pwLen = taggedPw.length < 128 ? taggedPw.length : 128;
      pkt.setRange(94, 94 + pwLen, taggedPw);

      writeUint32LE(pkt, 222, authTicket);
      writeUint32LE(pkt, 226, deviceId);
    } else {
      writeUint32LE(pkt, 4, deviceId);
      pkt[8] = 1;
      writeUint32LE(pkt, 9, authTicket);
    }
    return pkt;
  }

  static SdCardInfo parseDeviceInfoTlv(Uint8List tlvBytes) {
    bool hasSdCard = false;
    int totalMb = 0;
    int freeMb = 0;
    bool autoRecord = false;
    bool alarmRecord = false;
    bool audioRecord = false;
    String firmwareVersion = '';
    String cameraClock = '';

    int p = 0;
    while (p < tlvBytes.length) {
      if (tlvBytes[p] == 0xFF) break;
      if (tlvBytes[p] != 0xF1 || p + 5 > tlvBytes.length) break;

      final tag = tlvBytes[p + 2];
      final len = readUint16LE(tlvBytes, p + 3);
      final dataStart = p + 5;
      final dataEnd = dataStart + len;
      if (dataEnd > tlvBytes.length) break;

      if (tag == 0x02 && len >= 10) {
        hasSdCard = tlvBytes[dataStart + 1] != 0;
        totalMb = readUint32LE(tlvBytes, dataStart + 2);
        freeMb = readUint32LE(tlvBytes, dataStart + 6);
        autoRecord = len > 10 && tlvBytes[dataStart + 10] != 0;
        alarmRecord = len > 11 && tlvBytes[dataStart + 11] != 0;
        audioRecord = len > 12 && tlvBytes[dataStart + 12] != 0;
      } else if (tag == 0x04 && len > 0) {
        firmwareVersion = _readNullTerminatedAscii(tlvBytes, dataStart, len);
      } else if (tag == 0x06 && len > 4) {
        cameraClock = _readNullTerminatedAscii(tlvBytes, dataStart + 4, len - 4);
      }

      p = dataEnd;
    }

    return SdCardInfo(
      hasSdCard: hasSdCard,
      totalMb: totalMb,
      freeMb: freeMb,
      autoRecord: autoRecord,
      alarmRecord: alarmRecord,
      audioRecord: audioRecord,
      firmwareVersion: firmwareVersion,
      cameraClock: cameraClock,
    );
  }

  static String _readNullTerminatedAscii(Uint8List buf, int offset, int maxLen) {
    int end = offset;
    final limit = offset + maxLen;
    while (end < limit && end < buf.length && buf[end] != 0) {
      end++;
    }
    return ascii.decode(Uint8List.sublistView(buf, offset, end), allowInvalid: true).trim();
  }

  static Uint8List buildFormatSdPacket({
    required int deviceId,
    required int port,
    required int authTicket,
    required bool useCloudRelay,
  }) {
    final pkt = Uint8List(256);
    writeUint32LE(pkt, 0, 341);
    if (useCloudRelay) {
      writeUint32LE(pkt, 4, 1072);
      final hostBytes = ascii.encode('$deviceId.nvdvr.net');
      pkt.setRange(8, 8 + (hostBytes.length < 50 ? hostBytes.length : 50), hostBytes);
      writeUint32LE(pkt, 58, port);
      writeUint32LE(pkt, 62, deviceId);
      pkt[66] = 1;
      writeUint32LE(pkt, 67, authTicket);
    } else {
      writeUint32LE(pkt, 4, deviceId);
      pkt[8] = 1;
      writeUint32LE(pkt, 9, authTicket);
    }
    return pkt;
  }

  /// Melakukan autentikasi LAN-first lalu fallback ke Cloud Relay sesuai [ConnectionMode].
  static Future<({V380PlaybackEndpoint? endpoint, String? error, bool isAuthError})>
      authenticate(
    CameraConfig config, {
    String preferredRelayIp = '',
  }) async {
    String lastErr = '';

    if (config.connectionMode != ConnectionMode.cloudRelay &&
        config.ip.trim().isNotEmpty) {
      final lanClient = V380Client(
        ip: config.ip.trim(),
        port: config.port,
        deviceId: config.deviceId,
        username: config.username,
        password: config.password,
        streamQuality: config.hdQuality ? 1 : 0,
        useCloudRelay: false,
      );
      final lanAuth = await lanClient.getAuthTicket(
        connectTimeout: config.connectionMode == ConnectionMode.auto
            ? const Duration(milliseconds: 2200)
            : const Duration(seconds: 5),
      );
      if (lanAuth.success) {
        return (
          endpoint: V380PlaybackEndpoint(
            ip: config.ip.trim(),
            port: config.port,
            deviceVersion: lanAuth.deviceVersion,
            authTicket: lanAuth.authTicket,
            sessionId: lanAuth.sessionId,
            useCloudRelay: false,
            activeRoute: ActiveRoute.lan,
          ),
          error: null,
          isAuthError: false,
        );
      }
      if (lanAuth.isFatalAuthError) {
        return (endpoint: null, error: lanAuth.message, isAuthError: true);
      }
      lastErr = lanAuth.message;
    }

    if (config.connectionMode != ConnectionMode.lanOnly) {
      final fetched = await V380CloudDispatch.fetchRelayIps(config.deviceId);
      final candidates = <String>[
        if (preferredRelayIp.isNotEmpty) preferredRelayIp,
        ...fetched.where((e) => e != preferredRelayIp),
      ];

      for (final relayIp in candidates) {
        final relayClient = V380Client(
          ip: relayIp,
          port: 8800,
          deviceId: config.deviceId,
          username: config.username,
          password: config.password,
          streamQuality: config.hdQuality ? 1 : 0,
          useCloudRelay: true,
        );
        final relayAuth = await relayClient.getAuthTicket(
          connectTimeout: const Duration(seconds: 6),
        );
        if (relayAuth.success) {
          return (
            endpoint: V380PlaybackEndpoint(
              ip: relayIp,
              port: 8800,
              deviceVersion: relayAuth.deviceVersion,
              authTicket: relayAuth.authTicket,
              sessionId: relayAuth.sessionId,
              useCloudRelay: true,
              activeRoute: ActiveRoute.cloudRelay,
            ),
            error: null,
            isAuthError: false,
          );
        }
        if (relayAuth.isFatalAuthError) {
          return (endpoint: null, error: relayAuth.message, isAuthError: true);
        }
        lastErr = relayAuth.message;
      }

      if (candidates.isEmpty && lastErr.isEmpty) {
        lastErr = 'Gagal menghubungi server Cloud Relay V380.';
      }
    }

    return (
      endpoint: null,
      error: lastErr.isEmpty ? 'Tidak dapat terhubung ke kamera.' : lastErr,
      isAuthError: false,
    );
  }

  /// Mengambil daftar klip rekaman pada tanggal [date] (00:00:00..23:59:59).
  static Future<
      ({
        List<RecordingItem> items,
        V380PlaybackEndpoint? endpoint,
        String? error,
        bool isAuthError,
      })> fetchRecordings(
    CameraConfig config,
    DateTime date, {
    V380PlaybackEndpoint? cachedEndpoint,
  }) async {
    var endpoint = cachedEndpoint;
    if (endpoint == null) {
      final auth = await authenticate(config);
      if (auth.endpoint == null) {
        return (
          items: const <RecordingItem>[],
          endpoint: null,
          error: auth.error,
          isAuthError: auth.isAuthError,
        );
      }
      endpoint = auth.endpoint!;
    }

    final res = await _queryRecordingsOnEndpoint(config, date, endpoint);
    if (res.needReauth && cachedEndpoint != null) {
      final auth = await authenticate(config);
      if (auth.endpoint == null) {
        return (
          items: const <RecordingItem>[],
          endpoint: null,
          error: auth.error,
          isAuthError: auth.isAuthError,
        );
      }
      endpoint = auth.endpoint!;
      final retry = await _queryRecordingsOnEndpoint(config, date, endpoint);
      return (
        items: retry.items,
        endpoint: endpoint,
        error: retry.error,
        isAuthError: false,
      );
    }

    return (
      items: res.items,
      endpoint: endpoint,
      error: res.error,
      isAuthError: false,
    );
  }

  static Future<({List<RecordingItem> items, String? error, bool needReauth})>
      _queryRecordingsOnEndpoint(
    CameraConfig config,
    DateTime date,
    V380PlaybackEndpoint ep,
  ) async {
    Socket? sock;
    BufferedSocketReader? reader;
    try {
      sock = await Socket.connect(
        ep.ip,
        ep.port,
        timeout: const Duration(seconds: 6),
      );
      sock.setOption(SocketOption.tcpNoDelay, true);
      reader = BufferedSocketReader(sock);

      final start = DateTime(date.year, date.month, date.day, 0, 0, 0);
      final end = DateTime(date.year, date.month, date.day, 23, 59, 59);
      final pkt361 = buildRecordSearchPacket(
        deviceId: config.deviceId,
        port: ep.port,
        authTicket: ep.authTicket,
        start: start,
        end: end,
        useCloudRelay: ep.useCloudRelay,
      );
      sock.add(pkt361);
      await sock.flush();

      final resp461 = await readCommandBlock(
        reader,
        32,
        timeout: const Duration(seconds: 8),
      );
      if (resp461 == null || readUint32LE(resp461, 0) != 461) {
        return (
          items: const <RecordingItem>[],
          error: 'Gagal menerima respon pencarian rekaman.',
          needReauth: false,
        );
      }

      final status461 = readInt32LE(resp461, 4);
      if (status461 <= 0) {
        return (
          items: const <RecordingItem>[],
          error: 'Pencarian rekaman ditolak kamera (status=$status461).',
          needReauth: status461 == -5 || status461 == -12,
        );
      }

      final all = <RecordingItem>[];
      final seenKeys = <String>{};

      for (int page = 0; page < maxPagesPerSearch; page++) {
        sock.add(buildRecordPagePacket(page));
        await sock.flush();

        final resp462 = await readCommandBlock(
          reader,
          512,
          timeout: const Duration(seconds: 8),
        );
        if (resp462 == null || readUint32LE(resp462, 0) != 462) {
          break;
        }

        final pageItems = parseRecordListPage(resp462);
        if (pageItems.isEmpty) break;

        int addedOnPage = 0;
        for (final item in pageItems) {
          final k = '${item.fileId}_${item.startTime.millisecondsSinceEpoch}';
          if (seenKeys.add(k)) {
            all.add(item);
            addedOnPage++;
          }
        }

        if (addedOnPage == 0 || pageItems.length < entriesPerPage) {
          break;
        }
      }

      all.sort((a, b) => a.startTime.compareTo(b.startTime));
      return (items: all, error: null, needReauth: false);
    } on SocketException catch (e) {
      return (
        items: const <RecordingItem>[],
        error: 'Koneksi pencarian rekaman gagal: ${e.message}',
        needReauth: false,
      );
    } catch (e) {
      return (
        items: const <RecordingItem>[],
        error: 'Gagal membaca daftar rekaman: $e',
        needReauth: false,
      );
    } finally {
      await reader?.dispose();
      try {
        sock?.destroy();
      } catch (_) {}
    }
  }

  /// Mengambil info kapasitas SD Card (`cmd 365 -> 465` TLV).
  static Future<
      ({SdCardInfo? info, V380PlaybackEndpoint? endpoint, String? error})>
      fetchSdCardInfo(
    CameraConfig config, {
    V380PlaybackEndpoint? cachedEndpoint,
  }) async {
    var endpoint = cachedEndpoint;
    if (endpoint == null) {
      final auth = await authenticate(config);
      if (auth.endpoint == null) {
        return (info: null, endpoint: null, error: auth.error);
      }
      endpoint = auth.endpoint!;
    }

    final first = await _querySdInfoOnEndpoint(config, endpoint);
    if (first.needReauth && cachedEndpoint != null) {
      final auth = await authenticate(config);
      if (auth.endpoint == null) {
        return (info: null, endpoint: null, error: auth.error);
      }
      endpoint = auth.endpoint!;
      final retry = await _querySdInfoOnEndpoint(config, endpoint);
      return (info: retry.info, endpoint: endpoint, error: retry.error);
    }
    return (info: first.info, endpoint: endpoint, error: first.error);
  }

  static Future<({SdCardInfo? info, String? error, bool needReauth})>
      _querySdInfoOnEndpoint(
    CameraConfig config,
    V380PlaybackEndpoint ep,
  ) async {
    Socket? sock;
    BufferedSocketReader? reader;
    try {
      sock = await Socket.connect(
        ep.ip,
        ep.port,
        timeout: const Duration(seconds: 6),
      );
      sock.setOption(SocketOption.tcpNoDelay, true);
      reader = BufferedSocketReader(sock);

      sock.add(
        buildDeviceInfoPacket(
          deviceId: config.deviceId,
          port: ep.port,
          authTicket: ep.authTicket,
          username: config.username,
          password: config.password,
          useCloudRelay: ep.useCloudRelay,
        ),
      );
      await sock.flush();

      final hdr465 = await readCommandBlock(
        reader,
        12,
        timeout: const Duration(seconds: 8),
      );
      if (hdr465 == null || readUint32LE(hdr465, 0) != 465) {
        return (
          info: null,
          error: 'Gagal membaca header info SD Card dari kamera.',
          needReauth: false,
        );
      }

      final result = readUint32LE(hdr465, 4);
      if (result != 1001) {
        final code = readInt32LE(hdr465, 8);
        return (
          info: null,
          error: 'Kamera menolak permintaan info SD Card (res=$result, code=$code).',
          needReauth: code == -12 || result == 2002,
        );
      }

      final tlvBuilder = BytesBuilder(copy: false);
      while (true) {
        final marker = await reader.readByte(timeout: const Duration(seconds: 3));
        if (marker == null || marker == 0xFF) break;
        if (marker != 0xF1) break;

        final hdr4 = await reader.readExact(4, timeout: const Duration(seconds: 3));
        if (hdr4 == null || hdr4.length < 4) break;
        final tlvLen = readUint16LE(hdr4, 2);
        if (tlvLen > 16384) break;

        final valBytes = tlvLen == 0
            ? Uint8List(0)
            : await reader.readExact(tlvLen, timeout: const Duration(seconds: 3));
        if (valBytes == null || valBytes.length < tlvLen) break;

        tlvBuilder.addByte(marker);
        tlvBuilder.add(hdr4);
        tlvBuilder.add(valBytes);
      }

      final info = parseDeviceInfoTlv(tlvBuilder.takeBytes());
      return (info: info, error: null, needReauth: false);
    } on SocketException catch (e) {
      return (
        info: null,
        error: 'Gagal mengambil info SD Card: ${e.message}',
        needReauth: false,
      );
    } catch (e) {
      return (
        info: null,
        error: 'Kesalahan membaca info SD Card: $e',
        needReauth: false,
      );
    } finally {
      await reader?.dispose();
      try {
        sock?.destroy();
      } catch (_) {}
    }
  }

  /// Memformat SD Card kamera (`cmd 341 -> 441`).
  static Future<({bool success, String message})> formatSdCard(
    CameraConfig config, {
    V380PlaybackEndpoint? cachedEndpoint,
  }) async {
    var endpoint = cachedEndpoint;
    if (endpoint == null) {
      final auth = await authenticate(config);
      if (auth.endpoint == null) {
        return (
          success: false,
          message: auth.error ?? 'Gagal autentikasi sebelum format SD Card.',
        );
      }
      endpoint = auth.endpoint!;
    }

    final first = await _sendFormatOnEndpoint(config, endpoint);
    if (first.needReauth && cachedEndpoint != null) {
      final auth = await authenticate(config);
      if (auth.endpoint == null) {
        return (
          success: false,
          message: auth.error ?? 'Gagal autentikasi ulang sebelum format SD Card.',
        );
      }
      final retry = await _sendFormatOnEndpoint(config, auth.endpoint!);
      return (success: retry.success, message: retry.message);
    }
    return (success: first.success, message: first.message);
  }

  static Future<({bool success, String message, bool needReauth})>
      _sendFormatOnEndpoint(
    CameraConfig config,
    V380PlaybackEndpoint ep,
  ) async {
    Socket? sock;
    BufferedSocketReader? reader;
    try {
      sock = await Socket.connect(
        ep.ip,
        ep.port,
        timeout: const Duration(seconds: 6),
      );
      sock.setOption(SocketOption.tcpNoDelay, true);
      reader = BufferedSocketReader(sock);

      sock.add(
        buildFormatSdPacket(
          deviceId: config.deviceId,
          port: ep.port,
          authTicket: ep.authTicket,
          useCloudRelay: ep.useCloudRelay,
        ),
      );
      await sock.flush();

      final resp441 = await readCommandBlock(
        reader,
        32,
        timeout: const Duration(seconds: 12),
      );
      if (resp441 == null || readUint32LE(resp441, 0) != 441) {
        return (
          success: false,
          message: 'Tidak ada respon konfirmasi format dari kamera.',
          needReauth: false,
        );
      }

      final res = readUint32LE(resp441, 4);
      if (res == 1001) {
        return (
          success: true,
          message: 'SD Card berhasil diformat. Rekaman akan diperbarui.',
          needReauth: false,
        );
      }
      return (
        success: false,
        message: 'Kamera menolak format SD Card (kode=$res).',
        needReauth: res == 2002 || res == 1012,
      );
    } on SocketException catch (e) {
      return (
        success: false,
        message: 'Gagal menghubungi kamera untuk format SD Card: ${e.message}',
        needReauth: false,
      );
    } catch (e) {
      return (
        success: false,
        message: 'Kesalahan format SD Card: $e',
        needReauth: false,
      );
    } finally {
      await reader?.dispose();
      try {
        sock?.destroy();
      } catch (_) {}
    }
  }
}
