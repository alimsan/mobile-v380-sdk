import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import '../models/frame_data.dart';
import 'v380_nal_parser.dart';

class LocalRtspServer {
  static const int maxGopFrames = 60;

  final bool includeAudioInSdp;
  ServerSocket? _server;
  int _port = 0;
  bool _running = false;
  final Set<_RtspSession> _sessions = {};

  VideoCodec _codec = VideoCodec.unknown;
  Uint8List? _cachedVps;
  Uint8List? _cachedSps;
  Uint8List? _cachedPps;
  FrameData? _lastKeyframe;
  final List<FrameData> _gopFrames = [];
  int _width = 0;
  int _height = 0;
  int _streamGeneration = 1;
  int _keyframeSeq = 0;

  LocalRtspServer({this.includeAudioInSdp = true});

  void setDimensions(int width, int height) {
    if (width > 0 && height > 0) {
      _width = width;
      _height = height;
    }
  }

  int get port => _port;
  int get keyframeSeq => _keyframeSeq;
  Uint8List? get cachedSps =>
      _cachedSps == null ? null : Uint8List.fromList(_cachedSps!);
  bool get hasPlayingSession => _sessions.any((s) => s._playing);
  String get rtspUrl => 'rtsp://127.0.0.1:$_port/live/$_streamGeneration';
  VideoCodec get codec => _codec;
  bool get isReady =>
      _codec != VideoCodec.unknown &&
      ((_codec == VideoCodec.h264 && _cachedSps != null && _cachedPps != null) ||
          (_codec == VideoCodec.h265 &&
              _cachedVps != null &&
              _cachedSps != null &&
              _cachedPps != null) ||
          _lastKeyframe != null);

  void resetForReconnect() {
    _streamGeneration++;
    for (final s in _sessions.toList()) {
      s.close();
    }
    _sessions.clear();
    _codec = VideoCodec.unknown;
    _cachedVps = null;
    _cachedSps = null;
    _cachedPps = null;
    _lastKeyframe = null;
    _gopFrames.clear();
    _width = 0;
    _height = 0;
    _keyframeSeq = 0;
  }

  int gateSessionsForNextKeyframe() {
    for (final s in _sessions.toList()) {
      s.gateForNextKeyframe();
    }
    return _keyframeSeq;
  }

  Future<int> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _port = _server!.port;
    _running = true;
    _server!.listen(
      (Socket client) {
        if (!_running) {
          client.destroy();
          return;
        }
        client.setOption(SocketOption.tcpNoDelay, true);
        final session = _RtspSession(client, this);
        _sessions.add(session);
        session.start();
      },
      onError: (_) {},
      cancelOnError: false,
    );
    return _port;
  }

  void pushVideo(FrameData frame) {
    if (!_running) return;
    if (frame.codec != VideoCodec.unknown && _codec == VideoCodec.unknown) {
      _codec = frame.codec;
    }
    final activeCodec =
        frame.codec != VideoCodec.unknown ? frame.codec : _codec;
    final isIdr = V380NalParser.hasIdrSlice(frame.payload, activeCodec);
    _cacheParamSets(frame.payload, activeCodec, forceUpdate: isIdr);
    if (isIdr) {
      _lastKeyframe = frame;
      _keyframeSeq++;
      _gopFrames
        ..clear()
        ..add(frame);
    } else if (_gopFrames.isNotEmpty && _gopFrames.length < maxGopFrames) {
      _gopFrames.add(frame);
    }

    for (final s in _sessions.toList()) {
      s.pushVideo(frame, activeCodec, isIdr: isIdr);
    }
  }

  void pushAudio(FrameData frame) {
    if (!_running || !includeAudioInSdp) return;
    for (final s in _sessions.toList()) {
      s.pushAudio(frame);
    }
  }

  void _cacheParamSets(
    Uint8List payload,
    VideoCodec codec, {
    bool forceUpdate = false,
  }) {
    if (codec == VideoCodec.h265) {
      if (!forceUpdate &&
          _cachedVps != null &&
          _cachedSps != null &&
          _cachedPps != null) {
        return;
      }
      for (final nal in V380NalParser.parseNals(payload, VideoCodec.h265)) {
        if (nal.nalType == 32 && (forceUpdate || _cachedVps == null)) {
          _cachedVps = nal.bytes;
        }
        if (nal.nalType == 33 && (forceUpdate || _cachedSps == null)) {
          _cachedSps = nal.bytes;
        }
        if (nal.nalType == 34 && (forceUpdate || _cachedPps == null)) {
          _cachedPps = nal.bytes;
        }
      }
    } else if (codec == VideoCodec.h264) {
      if (!forceUpdate && _cachedSps != null && _cachedPps != null) return;
      for (final nal in V380NalParser.parseNals(payload, VideoCodec.h264)) {
        if (nal.nalType == 7 && (forceUpdate || _cachedSps == null)) {
          _cachedSps = nal.bytes;
        }
        if (nal.nalType == 8 && (forceUpdate || _cachedPps == null)) {
          _cachedPps = nal.bytes;
        }
      }
    }
  }

  String buildSdp() {
    final activeCodec =
        _codec == VideoCodec.unknown ? VideoCodec.h264 : _codec;
    final sb = StringBuffer()
      ..write('v=0\r\n')
      ..write('o=- 1 1 IN IP4 127.0.0.1\r\n')
      ..write('s=V380 Live\r\n')
      ..write('t=0 0\r\n')
      ..write('m=video 0 RTP/AVP 96\r\n');

    if (activeCodec == VideoCodec.h265) {
      sb.write('a=rtpmap:96 H265/90000\r\n');
      final parts = <String>[];
      if (_cachedVps != null) {
        parts.add('sprop-vps=${base64Encode(_cachedVps!)}');
      }
      if (_cachedSps != null) {
        parts.add('sprop-sps=${base64Encode(_cachedSps!)}');
      }
      if (_cachedPps != null) {
        parts.add('sprop-pps=${base64Encode(_cachedPps!)}');
      }
      if (parts.isNotEmpty) {
        sb.write('a=fmtp:96 ${parts.join(';')}\r\n');
      }
    } else {
      sb.write('a=rtpmap:96 H264/90000\r\n');
      if (_cachedSps != null && _cachedPps != null) {
        final sps = _cachedSps!;
        final spsB64 = base64Encode(sps);
        final ppsB64 = base64Encode(_cachedPps!);
        final pli = sps.length >= 4
            ? '${sps[1].toRadixString(16).padLeft(2, '0').toUpperCase()}'
                '${sps[2].toRadixString(16).padLeft(2, '0').toUpperCase()}'
                '${sps[3].toRadixString(16).padLeft(2, '0').toUpperCase()}'
            : '64001F';
        sb.write(
          'a=fmtp:96 packetization-mode=1;sprop-parameter-sets=$spsB64,$ppsB64;profile-level-id=$pli\r\n',
        );
      }
    }

    if (_width > 0 && _height > 0) {
      sb.write('a=framesize:96 $_width-$_height\r\n');
    }
    sb.write('a=control:trackID=0\r\n');
    if (includeAudioInSdp) {
      sb
        ..write('m=audio 0 RTP/AVP 8\r\n')
        ..write('a=rtpmap:8 PCMA/8000/1\r\n')
        ..write('a=control:trackID=1\r\n');
    }
    return sb.toString();
  }

  void _removeSession(_RtspSession session) {
    _sessions.remove(session);
  }

  Future<void> dispose() async {
    _running = false;
    _gopFrames.clear();
    _lastKeyframe = null;
    for (final s in _sessions.toList()) {
      s.close();
    }
    _sessions.clear();
    try {
      await _server?.close();
    } catch (_) {}
    _server = null;
  }
}

class _RtspSession {
  static final Random _rng = Random();
  final Socket _socket;
  final LocalRtspServer _server;

  bool _alive = true;
  bool _playing = false;
  bool _audioSetup = false;
  bool _waitingForKeyframe = true;
  int _videoCh = 0;
  int _audioCh = 2;
  int _videoSeq = 0;
  int _audioSeq = 0;
  final int _videoSsrc = _rng.nextInt(0x7FFFFFFF);
  final int _audioSsrc = _rng.nextInt(0x7FFFFFFF);
  int _generatedVideoTs = 0;
  int _generatedAudioTs = 0;
  final StringBuffer _recvBuf = StringBuffer();
  StreamSubscription<Uint8List>? _sub;

  _RtspSession(this._socket, this._server);

  void gateForNextKeyframe() {
    _waitingForKeyframe = true;
  }

  void start() {
    _socket.done.catchError((_) {});
    _sub = _socket.listen(
      (Uint8List data) {
        if (!_alive) return;
        _recvBuf.write(ascii.decode(data, allowInvalid: true));
        var raw = _recvBuf.toString();
        while (true) {
          final end = raw.indexOf('\r\n\r\n');
          if (end < 0) break;
          final req = raw.substring(0, end + 4);
          raw = raw.substring(end + 4);
          _handleRequest(req);
        }
        _recvBuf
          ..clear()
          ..write(raw);
      },
      onError: (_) => close(),
      onDone: close,
      cancelOnError: true,
    );
  }

  void _handleRequest(String req) {
    final lines = req.split('\r\n');
    if (lines.isEmpty) return;

    final firstParts = lines[0].split(' ');
    final method = firstParts.isNotEmpty ? firstParts[0].trim() : '';
    final url = firstParts.length > 1 ? firstParts[1].trim() : '';

    String cseq = '0';
    String transport = '';
    for (final line in lines) {
      final lower = line.toLowerCase();
      if (lower.startsWith('cseq:')) {
        cseq = line.substring(5).trim();
      } else if (lower.startsWith('transport:')) {
        transport = line;
      }
    }

    switch (method) {
      case 'OPTIONS':
        _reply(
          cseq,
          ['Public: OPTIONS, DESCRIBE, SETUP, PLAY, GET_PARAMETER, PAUSE, TEARDOWN'],
        );
      case 'DESCRIBE':
        final sdp = _server.buildSdp();
        final sdpBytes = ascii.encode(sdp);
        _sendString(
          'RTSP/1.0 200 OK\r\n'
          'CSeq: $cseq\r\n'
          'Content-Type: application/sdp\r\n'
          'Content-Length: ${sdpBytes.length}\r\n\r\n'
          '$sdp',
        );
      case 'SETUP':
        final isAudio = url.contains('trackID=1');
        int ch = isAudio ? 2 : 0;
        final match = RegExp(r'interleaved=(\d+)-(\d+)').firstMatch(transport);
        if (match != null) {
          ch = int.tryParse(match.group(1)!) ?? ch;
        }
        if (isAudio) {
          _audioCh = ch;
          _audioSetup = true;
        } else {
          _videoCh = ch;
        }
        _reply(cseq, [
          'Transport: RTP/AVP/TCP;unicast;interleaved=$ch-${ch + 1}',
          'Session: 1',
        ]);
      case 'PLAY':
        final baseUrl =
            url.endsWith('/') ? url.substring(0, url.length - 1) : url;
        final rtpInfo = _server.includeAudioInSdp
            ? 'RTP-Info: url=$baseUrl/trackID=0;seq=$_videoSeq,url=$baseUrl/trackID=1;seq=$_audioSeq'
            : 'RTP-Info: url=$baseUrl/trackID=0;seq=$_videoSeq';
        _reply(cseq, [
          'Session: 1',
          rtpInfo,
        ]);
        _playing = true;
        _waitingForKeyframe = false;
        if (_server._gopFrames.isNotEmpty) {
          final snapshot = List<FrameData>.from(_server._gopFrames);
          for (int i = 0; i < snapshot.length; i++) {
            pushVideo(snapshot[i], _server.codec, isIdr: i == 0);
          }
        } else {
          final cached = _server._lastKeyframe;
          if (cached != null) {
            pushVideo(cached, _server.codec, isIdr: true);
          }
        }
      case 'GET_PARAMETER':
      case 'PAUSE':
        _reply(cseq, ['Session: 1']);
      case 'TEARDOWN':
        _reply(cseq, ['Session: 1']);
        close();
      default:
        _sendString('RTSP/1.0 501 Not Implemented\r\nCSeq: $cseq\r\n\r\n');
    }
  }

  void _reply(String cseq, List<String> headers) {
    final sb = StringBuffer()
      ..write('RTSP/1.0 200 OK\r\n')
      ..write('CSeq: $cseq\r\n');
    for (final h in headers) {
      sb.write('$h\r\n');
    }
    sb.write('\r\n');
    _sendString(sb.toString());
  }

  void _sendString(String s) {
    if (!_alive) return;
    try {
      _socket.add(ascii.encode(s));
    } catch (_) {
      close();
    }
  }

  void pushVideo(
    FrameData frame,
    VideoCodec activeCodec, {
    required bool isIdr,
  }) {
    if (!_playing || !_alive) return;
    if (_waitingForKeyframe) {
      if (!isIdr) return;
      _waitingForKeyframe = false;
    }

    final int rts;
    if (frame.timestamp > 0) {
      rts = (frame.timestamp * 90) & 0xFFFFFFFF;
    } else {
      _generatedVideoTs = (_generatedVideoTs + 3600) & 0xFFFFFFFF;
      rts = _generatedVideoTs;
    }

    final codec = activeCodec == VideoCodec.unknown
        ? (frame.codec == VideoCodec.unknown ? VideoCodec.h264 : frame.codec)
        : activeCodec;

    final nalPayloads = <Uint8List>[];
    if (isIdr && !V380NalParser.hasParameterSets(frame.payload, codec)) {
      if (codec == VideoCodec.h265 && _server._cachedVps != null) {
        nalPayloads.add(_server._cachedVps!);
      }
      if (_server._cachedSps != null) {
        nalPayloads.add(_server._cachedSps!);
      }
      if (_server._cachedPps != null) {
        nalPayloads.add(_server._cachedPps!);
      }
    }
    for (final nalUnit in V380NalParser.parseNals(frame.payload, codec)) {
      if (nalUnit.bytes.isNotEmpty) {
        nalPayloads.add(nalUnit.bytes);
      }
    }
    if (nalPayloads.isEmpty) return;

    const mtu = 1400;
    for (int i = 0; i < nalPayloads.length; i++) {
      final nal = nalPayloads[i];
      final isLastNal = i == nalPayloads.length - 1;
      if (nal.length <= mtu) {
        _sendRtp(
          channel: _videoCh,
          pt: 96,
          seq: _videoSeq,
          ts: rts,
          ssrc: _videoSsrc,
          payload: nal,
          offset: 0,
          length: nal.length,
          marker: isLastNal,
        );
        _videoSeq = (_videoSeq + 1) & 0xFFFF;
      } else if (codec == VideoCodec.h265) {
        _sendH265Fragmented(nal, rts, mtu, isLastNal: isLastNal);
      } else {
        _sendH264Fragmented(nal, rts, mtu, isLastNal: isLastNal);
      }
    }
  }

  void _sendH264Fragmented(
    Uint8List nal,
    int rts,
    int mtu, {
    required bool isLastNal,
  }) {
    final nalHdr = nal[0];
    final fuInd = (nalHdr & 0xE0) | 28;
    int offset = 1;
    bool first = true;

    while (offset < nal.length) {
      final remaining = nal.length - offset;
      final chunk = remaining < (mtu - 2) ? remaining : (mtu - 2);
      final last = offset + chunk >= nal.length;

      int fuHdr = nalHdr & 0x1F;
      if (first) fuHdr |= 0x80;
      if (last) fuHdr |= 0x40;

      final frag = Uint8List(2 + chunk);
      frag[0] = fuInd;
      frag[1] = fuHdr;
      frag.setRange(2, 2 + chunk, nal, offset);

      _sendRtp(
        channel: _videoCh,
        pt: 96,
        seq: _videoSeq,
        ts: rts,
        ssrc: _videoSsrc,
        payload: frag,
        offset: 0,
        length: frag.length,
        marker: isLastNal && last,
      );
      _videoSeq = (_videoSeq + 1) & 0xFFFF;
      offset += chunk;
      first = false;
    }
  }

  void _sendH265Fragmented(
    Uint8List nal,
    int rts,
    int mtu, {
    required bool isLastNal,
  }) {
    if (nal.length < 3) return;
    final b0 = nal[0];
    final b1 = nal[1];
    final nalType = (b0 >> 1) & 0x3F;
    final fuHdr0 = (b0 & 0x81) | (49 << 1); // PayloadHdr byte 0 with type=49
    final fuHdr1 = b1;

    int offset = 2;
    bool first = true;
    while (offset < nal.length) {
      final remaining = nal.length - offset;
      final chunk = remaining < (mtu - 3) ? remaining : (mtu - 3);
      final last = offset + chunk >= nal.length;

      int fuHeader = nalType & 0x3F;
      if (first) fuHeader |= 0x80;
      if (last) fuHeader |= 0x40;

      final frag = Uint8List(3 + chunk);
      frag[0] = fuHdr0;
      frag[1] = fuHdr1;
      frag[2] = fuHeader;
      frag.setRange(3, 3 + chunk, nal, offset);

      _sendRtp(
        channel: _videoCh,
        pt: 96,
        seq: _videoSeq,
        ts: rts,
        ssrc: _videoSsrc,
        payload: frag,
        offset: 0,
        length: frag.length,
        marker: isLastNal && last,
      );
      _videoSeq = (_videoSeq + 1) & 0xFFFF;
      offset += chunk;
      first = false;
    }
  }

  void pushAudio(FrameData frame) {
    if (!_playing || !_alive || !_server.includeAudioInSdp || !_audioSetup) {
      return;
    }
    int rts = frame.timestamp > 0
        ? (frame.timestamp * 8) & 0xFFFFFFFF
        : _generatedAudioTs;
    const chunkSize = 160;
    for (int off = 0; off < frame.payload.length; off += chunkSize) {
      final remaining = frame.payload.length - off;
      final len = remaining < chunkSize ? remaining : chunkSize;
      _sendRtp(
        channel: _audioCh,
        pt: 8,
        seq: _audioSeq,
        ts: rts,
        ssrc: _audioSsrc,
        payload: frame.payload,
        offset: off,
        length: len,
        marker: false,
      );
      _audioSeq = (_audioSeq + 1) & 0xFFFF;
      rts = (rts + len) & 0xFFFFFFFF;
    }
    _generatedAudioTs = rts;
  }

  void _sendRtp({
    required int channel,
    required int pt,
    required int seq,
    required int ts,
    required int ssrc,
    required Uint8List payload,
    required int offset,
    required int length,
    required bool marker,
  }) {
    if (!_alive) return;
    final rtpLen = 12 + length;
    final packet = Uint8List(4 + rtpLen);
    packet[0] = 0x24;
    packet[1] = channel & 0xFF;
    packet[2] = (rtpLen >> 8) & 0xFF;
    packet[3] = rtpLen & 0xFF;

    packet[4] = 0x80;
    packet[5] = (marker ? 0x80 : 0) | (pt & 0x7F);
    packet[6] = (seq >> 8) & 0xFF;
    packet[7] = seq & 0xFF;
    packet[8] = (ts >> 24) & 0xFF;
    packet[9] = (ts >> 16) & 0xFF;
    packet[10] = (ts >> 8) & 0xFF;
    packet[11] = ts & 0xFF;
    packet[12] = (ssrc >> 24) & 0xFF;
    packet[13] = (ssrc >> 16) & 0xFF;
    packet[14] = (ssrc >> 8) & 0xFF;
    packet[15] = ssrc & 0xFF;
    packet.setRange(16, 16 + length, payload, offset);

    try {
      _socket.add(packet);
    } catch (_) {
      close();
    }
  }

  void close() {
    if (!_alive) return;
    _alive = false;
    _playing = false;
    _sub?.cancel();
    _server._removeSession(this);
    _socket.destroy();
  }
}
