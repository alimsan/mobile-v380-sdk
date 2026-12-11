import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'icam365_models.dart';

class TangeSignalingClient {
  static const int _msgOffer = 0x00;
  static const int _msgAnswer = 0x01;
  static const int _msgConfig = 0x02;
  static const int _msgCandidate = 0x03;
  static const int _msgHangup = 0x04;

  static const String _alnum =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  static const String _hexLower = '0123456789abcdef';
  static const String _hexUpper = '0123456789ABCDEF';

  Socket? _socket;
  StreamSubscription<Uint8List>? _sub;
  final BytesBuilder _rxBuf = BytesBuilder(copy: false);
  final Completer<void> _configReady = Completer<void>();
  final Completer<void> _answerReady = Completer<void>();
  final Completer<void> _candidateReady = Completer<void>();

  String _clientId = '';
  String _appKey = '';
  String _deviceUuid = '';
  String _sessionId = '';
  String _localUfrag = '';
  String _localPwd = '';

  String _remoteUfrag = '';
  String _remotePwd = '';
  Uint8List? _key16;
  final List<TangeTurnServer> _turnServers = [];
  final List<TangeIceCandidate> _remoteCandidates = [];
  int _outCandidateSeq = 2;

  static String randomString(String charset, int length, [Random? random]) {
    final rng = random ?? Random.secure();
    final sb = StringBuffer();
    for (int i = 0; i < length; i++) {
      sb.write(charset[rng.nextInt(charset.length)]);
    }
    return sb.toString();
  }

  static Uint8List lengthPrefixedAscii(String text) {
    final b = ascii.encode(text);
    final out = Uint8List(1 + b.length);
    out[0] = b.length & 0xFF;
    out.setRange(1, out.length, b);
    return out;
  }

  static Uint8List buildOfferPacket({
    required String clientId,
    required String appKey,
    required String deviceUuid,
    required String sessionId,
    required String fingerprint,
    required String localUfrag,
    required String localPwd,
  }) {
    final body = BytesBuilder(copy: false)
      ..add(lengthPrefixedAscii(clientId))
      ..add(lengthPrefixedAscii(appKey))
      ..add(lengthPrefixedAscii(deviceUuid))
      ..add(lengthPrefixedAscii(sessionId))
      ..add(const [0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x01, 0x01, 0x30])
      ..add(lengthPrefixedAscii(fingerprint))
      ..add(lengthPrefixedAscii(localUfrag))
      ..add(lengthPrefixedAscii(localPwd))
      ..add(const [0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00])
      ..add(lengthPrefixedAscii('empty'));
    return _wrapHeader(_msgOffer, 0x0010, 1, body.takeBytes());
  }

  static Uint8List buildCandidatePacket({
    required int seq,
    required String clientId,
    required String appKey,
    required String deviceUuid,
    required String sessionId,
    required String candidateType,
    required String ip,
    required int port,
    String relatedIp = '',
    int relatedPort = 0,
    int candidateFoundationId = 842163049,
  }) {
    final inner = BytesBuilder(copy: false)
      ..add(_fixedAscii('0', 8))
      ..add(_fixedAscii('udp', 8))
      ..add(_fixedAscii(candidateType, 8))
      ..add(const [0x00, 0x01])
      ..add(_uint16BE(port))
      ..add(
        candidateType == 'host'
            ? const [0x7E, 0x7C, 0x1E, 0xFF]
            : const [0x01, 0x7C, 0x1E, 0xFF],
      )
      ..add(lengthPrefixedAscii(ip))
      ..add(lengthPrefixedAscii('candidate:$candidateFoundationId'));

    if (relatedIp.isNotEmpty) {
      inner
        ..add(lengthPrefixedAscii(relatedIp))
        ..add(_uint16BE(relatedPort));
    } else {
      inner.add(const [0x00, 0x00, 0x00]);
    }

    final innerBytes = inner.takeBytes();
    final full = BytesBuilder(copy: false)
      ..add(lengthPrefixedAscii(clientId))
      ..add(lengthPrefixedAscii(appKey))
      ..add(lengthPrefixedAscii(deviceUuid))
      ..add(lengthPrefixedAscii(sessionId))
      ..add(const [0x00, 0x00, 0x01])
      ..addByte(innerBytes.length & 0xFF)
      ..add(innerBytes);

    return _wrapHeader(_msgCandidate, 0x0010, seq, full.takeBytes());
  }

  static Uint8List buildHangupPacket({
    required String clientId,
    required String appKey,
    required String deviceUuid,
    required String sessionId,
  }) {
    final body = BytesBuilder(copy: false)
      ..add(lengthPrefixedAscii(clientId))
      ..add(lengthPrefixedAscii(appKey))
      ..add(lengthPrefixedAscii(deviceUuid))
      ..add(lengthPrefixedAscii(sessionId))
      ..add(const [0x00, 0x00]);
    return _wrapHeader(_msgHangup, 0x0000, 0, body.takeBytes());
  }

  static Uint8List _wrapHeader(int msgType, int flags, int seq, Uint8List body) {
    final totalLen = 12 + body.length;
    final out = Uint8List(totalLen);
    final bd = ByteData.sublistView(out);
    bd.setUint32(0, 0, Endian.big);
    out[4] = 0x01;
    out[5] = msgType & 0xFF;
    bd.setUint16(6, totalLen, Endian.big);
    bd.setUint16(8, flags, Endian.big);
    bd.setUint16(10, seq, Endian.big);
    out.setRange(12, totalLen, body);
    return out;
  }

  static Uint8List _fixedAscii(String text, int width) {
    final out = Uint8List(width);
    final b = ascii.encode(text);
    final copyLen = b.length < width ? b.length : width;
    out.setRange(0, copyLen, b);
    return out;
  }

  static Uint8List _uint16BE(int value) {
    return Uint8List.fromList([(value >> 8) & 0xFF, value & 0xFF]);
  }

  static ({List<TangeTurnServer> servers, Uint8List? key16}) parseConfigPacket(
    Uint8List pkt,
  ) {
    final servers = <TangeTurnServer>[];
    Uint8List? key16;

    if (pkt.length < 20) return (servers: servers, key16: null);
    int p = 12;
    if (p >= pkt.length) return (servers: servers, key16: null);
    p += 1 + pkt[p]; // devId
    p += 1; // 0x00
    if (p >= pkt.length) return (servers: servers, key16: null);
    p += 1 + pkt[p]; // clientId
    if (p >= pkt.length) return (servers: servers, key16: null);
    p += 1 + pkt[p]; // sessionId
    p += 2; // 0x00 0x00
    if (p >= pkt.length) return (servers: servers, key16: null);

    final scnt = pkt[p++];
    for (int i = 0; i < scnt; i++) {
      if (p >= pkt.length) break;
      final elen = pkt[p++];
      final endp = p + elen;
      if (endp > pkt.length || p >= endp) break;

      final hl = pkt[p++];
      if (p + hl > endp) break;
      final host = ascii.decode(pkt.sublist(p, p + hl), allowInvalid: true);
      p += hl;

      if (p >= endp) break;
      final ul = pkt[p++];
      if (p + ul > endp) break;
      final user = ascii.decode(pkt.sublist(p, p + ul), allowInvalid: true);
      p += ul;

      if (p >= endp) break;
      final pl = pkt[p++];
      if (p + pl + 3 > endp) break;
      final pwd = ascii.decode(pkt.sublist(p, p + pl), allowInvalid: true);
      p += pl;

      final port = (pkt[p] << 8) | pkt[p + 1];
      final proto = pkt[p + 2];
      servers.add(
        TangeTurnServer(
          host: host,
          port: port,
          protocol: proto,
          username: user,
          password: pwd,
        ),
      );
      p = endp;
    }

    // Marker [0,0,0,0,0,1] diikuti 16-byte key16
    for (int i = p; i + 22 <= pkt.length; i++) {
      if (pkt[i] == 0 &&
          pkt[i + 1] == 0 &&
          pkt[i + 2] == 0 &&
          pkt[i + 3] == 0 &&
          pkt[i + 4] == 0 &&
          pkt[i + 5] == 1) {
        key16 = Uint8List.fromList(pkt.sublist(i + 6, i + 22));
        break;
      }
    }

    return (servers: servers, key16: key16);
  }

  static ({String ufrag, String pwd})? parseAnswerPacket(Uint8List pkt) {
    final tag = ascii.encode('sha-256 ');
    final idx = _indexOfBytes(pkt, tag, 12);
    if (idx <= 0) return null;
    final fpLen = pkt[idx - 1];
    int p = idx + fpLen;
    if (p >= pkt.length) return null;
    final ul = pkt[p++];
    if (p + ul >= pkt.length) return null;
    final ufrag = ascii.decode(pkt.sublist(p, p + ul), allowInvalid: true);
    p += ul;
    final pl = pkt[p++];
    if (p + pl > pkt.length) return null;
    final pwd = ascii.decode(pkt.sublist(p, p + pl), allowInvalid: true);
    return (ufrag: ufrag, pwd: pwd);
  }

  static TangeIceCandidate? parseCandidatePacket(Uint8List pkt) {
    if (pkt.length < 48) return null;
    int pos = _indexOfBytes(pkt, ascii.encode('UDP\x00'), 24);
    if (pos < 0) pos = _indexOfBytes(pkt, ascii.encode('udp\x00'), 24);
    if (pos < 0 || pos + 26 > pkt.length) return null;

    final typeBytes = pkt.sublist(pos + 8, pos + 16);
    final nullIdx = typeBytes.indexOf(0);
    final ctype = ascii.decode(
      nullIdx >= 0 ? typeBytes.sublist(0, nullIdx) : typeBytes,
      allowInvalid: true,
    );
    final port = (pkt[pos + 18] << 8) | pkt[pos + 19];
    final ipLen = pkt[pos + 24];
    if (ipLen <= 0 || pos + 25 + ipLen > pkt.length) return null;
    final ip = ascii.decode(
      pkt.sublist(pos + 25, pos + 25 + ipLen),
      allowInvalid: true,
    );
    if (ip.isEmpty || port <= 0) return null;
    return TangeIceCandidate(type: ctype, ip: ip, port: port);
  }

  static int _indexOfBytes(Uint8List haystack, List<int> needle, int start) {
    for (int i = start; i <= haystack.length - needle.length; i++) {
      bool match = true;
      for (int j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }

  Future<TangeSignalResult> connectAndNegotiate({
    required Icam365ParsedSignalConfig signalConfig,
    required String deviceUuid,
    Duration timeout = const Duration(seconds: 6),
    void Function(TangeIceCandidate candidate)? onCandidate,
  }) async {
    _appKey = signalConfig.appKey;
    _deviceUuid = deviceUuid.trim();
    _clientId = '4a5920020-${randomString(_hexLower, 16)}';
    _sessionId = randomString(_hexUpper, 8);
    _localUfrag = randomString(_alnum, 4);
    _localPwd = randomString(_alnum, 24);

    final rng = Random.secure();
    final fpHex = List<String>.generate(
      32,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0').toUpperCase(),
    ).join(':');
    final fingerprint = 'sha-256 $fpHex';

    Socket? connected;
    Object? lastErr;
    for (final ep in signalConfig.servers) {
      try {
        connected = await Socket.connect(
          ep.host,
          ep.port,
          timeout: const Duration(seconds: 4),
        );
        connected.setOption(SocketOption.tcpNoDelay, true);
        break;
      } catch (e) {
        lastErr = e;
      }
    }
    if (connected == null) {
      throw SocketException(
        'Gagal terhubung ke server signaling iCam365: $lastErr',
      );
    }

    _socket = connected;
    _sub = connected.listen(
      (chunk) => _onData(chunk, onCandidate),
      onError: (_) {},
      onDone: () {},
      cancelOnError: true,
    );

    final offer = buildOfferPacket(
      clientId: _clientId,
      appKey: _appKey,
      deviceUuid: _deviceUuid,
      sessionId: _sessionId,
      fingerprint: fingerprint,
      localUfrag: _localUfrag,
      localPwd: _localPwd,
    );
    connected.add(offer);

    try {
      await Future.wait([
        _configReady.future,
        _answerReady.future,
        _candidateReady.future,
      ]).timeout(timeout);
    } on TimeoutException {
      if (_key16 == null || _remoteUfrag.isEmpty || _remotePwd.isEmpty) {
        throw TimeoutException(
          'Timeout negosiasi signaling iCam365 (kamera tidak merespons).',
        );
      }
    }

    return TangeSignalResult(
      clientId: _clientId,
      sessionId: _sessionId,
      localUfrag: _localUfrag,
      localPwd: _localPwd,
      remoteUfrag: _remoteUfrag,
      remotePwd: _remotePwd,
      key16: _key16!,
      turnServers: List<TangeTurnServer>.unmodifiable(_turnServers),
      remoteCandidates: List<TangeIceCandidate>.unmodifiable(_remoteCandidates),
    );
  }

  void sendCandidate({
    required String type,
    required String ip,
    required int port,
    String relatedIp = '',
    int relatedPort = 0,
  }) {
    final sock = _socket;
    if (sock == null) return;
    try {
      final pkt = buildCandidatePacket(
        seq: _outCandidateSeq++,
        clientId: _clientId,
        appKey: _appKey,
        deviceUuid: _deviceUuid,
        sessionId: _sessionId,
        candidateType: type,
        ip: ip,
        port: port,
        relatedIp: relatedIp,
        relatedPort: relatedPort,
      );
      sock.add(pkt);
    } catch (_) {}
  }

  Future<void> sendHangupAndClose() async {
    final sock = _socket;
    if (sock != null && _clientId.isNotEmpty) {
      try {
        sock.add(
          buildHangupPacket(
            clientId: _clientId,
            appKey: _appKey,
            deviceUuid: _deviceUuid,
            sessionId: _sessionId,
          ),
        );
        await sock.flush().timeout(const Duration(milliseconds: 250));
      } catch (_) {}
    }
    await close();
  }

  Future<void> close() async {
    try {
      await _sub?.cancel();
    } catch (_) {}
    _sub = null;
    try {
      _socket?.destroy();
    } catch (_) {}
    _socket = null;
  }

  void _onData(
    Uint8List chunk,
    void Function(TangeIceCandidate candidate)? onCandidate,
  ) {
    _rxBuf.add(chunk);
    var bytes = _rxBuf.takeBytes();
    int offset = 0;

    while (offset + 12 <= bytes.length) {
      final msgType = bytes[offset + 5];
      final mlen = (bytes[offset + 6] << 8) | bytes[offset + 7];
      if (mlen < 12 || offset + mlen > bytes.length) break;
      final pkt = Uint8List.sublistView(bytes, offset, offset + mlen);
      offset += mlen;

      if (msgType == _msgConfig) {
        final cfg = parseConfigPacket(pkt);
        _turnServers
          ..clear()
          ..addAll(cfg.servers);
        if (cfg.key16 != null) {
          _key16 = cfg.key16;
          if (!_configReady.isCompleted) _configReady.complete();
        }
      } else if (msgType == _msgAnswer) {
        final ans = parseAnswerPacket(pkt);
        if (ans != null) {
          _remoteUfrag = ans.ufrag;
          _remotePwd = ans.pwd;
          if (!_answerReady.isCompleted) _answerReady.complete();
        }
      } else if (msgType == _msgCandidate) {
        final cand = parseCandidatePacket(pkt);
        if (cand != null) {
          _remoteCandidates.add(cand);
          onCandidate?.call(cand);
          if (!_candidateReady.isCompleted) _candidateReady.complete();
        }
      }
    }

    if (offset < bytes.length) {
      _rxBuf.add(Uint8List.sublistView(bytes, offset));
    }
  }
}
