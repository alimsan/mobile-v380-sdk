import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'icam365_crypto.dart';

class StunAddress {
  final String ip;
  final int port;

  const StunAddress(this.ip, this.port);

  @override
  String toString() => '$ip:$port';
}

class ParsedStunPacket {
  final int messageType;
  final Uint8List transactionId;
  final Map<int, Uint8List> attributes;

  const ParsedStunPacket({
    required this.messageType,
    required this.transactionId,
    required this.attributes,
  });

  String attrString(int type) {
    final bytes = attributes[type];
    if (bytes == null) return '';
    return utf8.decode(bytes, allowMalformed: true);
  }

  int? attrInt(int type) {
    final bytes = attributes[type];
    if (bytes == null || bytes.length < 4) return null;
    return ByteData.sublistView(bytes).getUint32(0, Endian.big);
  }
}

class TurnTcpFrame {
  final bool isChannelData;
  final int? channelNumber;
  final Uint8List payload;

  const TurnTcpFrame.channelData({
    required int channel,
    required this.payload,
  })  : isChannelData = true,
        channelNumber = channel;

  const TurnTcpFrame.stun(this.payload)
      : isChannelData = false,
        channelNumber = null;
}

class TurnTcpFramingBuffer {
  Uint8List _buf = Uint8List(0);
  int _readOffset = 0;

  void add(Uint8List chunk) {
    if (chunk.isEmpty) return;
    final remaining = _buf.length - _readOffset;
    if (remaining == 0) {
      _buf = Uint8List.fromList(chunk);
      _readOffset = 0;
      return;
    }
    final next = Uint8List(remaining + chunk.length);
    next.setRange(0, remaining, _buf, _readOffset);
    next.setRange(remaining, next.length, chunk);
    _buf = next;
    _readOffset = 0;
  }

  List<TurnTcpFrame> takeFrames() {
    final frames = <TurnTcpFrame>[];
    while (_buf.length - _readOffset >= 4) {
      final b0 = _buf[_readOffset];
      final b1 = _buf[_readOffset + 1];
      final first2 = (b0 << 8) | b1;

      if (first2 >= 0x4000 && first2 <= 0x7FFF) {
        final clen = (_buf[_readOffset + 2] << 8) | _buf[_readOffset + 3];
        final padded = (clen + 3) & ~3;
        if (_buf.length - _readOffset < 4 + padded) break;
        final payload = Uint8List.fromList(
          _buf.sublist(_readOffset + 4, _readOffset + 4 + clen),
        );
        _readOffset += 4 + padded;
        frames.add(TurnTcpFrame.channelData(channel: first2, payload: payload));
      } else if ((first2 & 0xC000) == 0) {
        if (_buf.length - _readOffset < 20) break;
        final mlen = (_buf[_readOffset + 2] << 8) | _buf[_readOffset + 3];
        if (_buf.length - _readOffset < 20 + mlen) break;
        final pkt = Uint8List.fromList(
          _buf.sublist(_readOffset, _readOffset + 20 + mlen),
        );
        _readOffset += 20 + mlen;
        frames.add(TurnTcpFrame.stun(pkt));
      } else {
        throw const FormatException('Stream TURN TCP tidak sinkron.');
      }
    }

    if (_readOffset > 0) {
      final remaining = _buf.length - _readOffset;
      if (remaining == 0) {
        _buf = Uint8List(0);
      } else if (_readOffset > 4096) {
        _buf = Uint8List.fromList(_buf.sublist(_readOffset));
      } else {
        return frames;
      }
      _readOffset = 0;
    }
    return frames;
  }

  void clear() {
    _buf = Uint8List(0);
    _readOffset = 0;
  }
}

class TangeStunTurn {
  static const int magicCookie = 0x2112A442;
  static const List<int> _magicBytes = <int>[0x21, 0x12, 0xA4, 0x42];

  // STUN / TURN message types
  static const int bindingRequest = 0x0001;
  static const int bindingResponse = 0x0101;
  static const int allocateRequest = 0x0003;
  static const int allocateResponse = 0x0103;
  static const int allocateError = 0x0113;
  static const int refreshRequest = 0x0004;
  static const int createPermissionRequest = 0x0008;
  static const int createPermissionResponse = 0x0108;
  static const int channelBindRequest = 0x0009;
  static const int channelBindResponse = 0x0109;
  static const int sendIndication = 0x0016;
  static const int dataIndication = 0x0017;

  // STUN / TURN attributes
  static const int attrUsername = 0x0006;
  static const int attrMessageIntegrity = 0x0008;
  static const int attrErrorCode = 0x0009;
  static const int attrChannelNumber = 0x000C;
  static const int attrLifetime = 0x000D;
  static const int attrXorPeerAddress = 0x0012;
  static const int attrData = 0x0013;
  static const int attrRealm = 0x0014;
  static const int attrNonce = 0x0015;
  static const int attrXorRelayedAddress = 0x0016;
  static const int attrRequestedTransport = 0x0019;
  static const int attrXorMappedAddress = 0x0020;
  static const int attrPriority = 0x0024;
  static const int attrUseCandidate = 0x0025;
  static const int attrFingerprint = 0x8028;
  static const int attrIceControlling = 0x802A;

  static final Random _rng = Random.secure();

  static bool isStunPacket(Uint8List data) {
    return data.length >= 20 &&
        (data[0] & 0xC0) == 0 &&
        data[4] == 0x21 &&
        data[5] == 0x12 &&
        data[6] == 0xA4 &&
        data[7] == 0x42;
  }

  static Uint8List randomTransactionId([Random? random]) {
    final rng = random ?? _rng;
    return Uint8List.fromList(
      List<int>.generate(12, (_) => rng.nextInt(256)),
    );
  }

  static Uint8List buildAttr(int type, Uint8List value) {
    final pad = (4 - (value.length % 4)) % 4;
    final out = Uint8List(4 + value.length + pad);
    final bd = ByteData.sublistView(out);
    bd.setUint16(0, type, Endian.big);
    bd.setUint16(2, value.length, Endian.big);
    out.setRange(4, 4 + value.length, value);
    return out;
  }

  static Uint8List buildStringAttr(int type, String text) {
    return buildAttr(type, Uint8List.fromList(utf8.encode(text)));
  }

  static Uint8List encodeXorAddress(String ip, int port) {
    final parts = ip.split('.');
    if (parts.length != 4) {
      throw ArgumentError.value(ip, 'ip', 'Invalid IPv4 address');
    }
    final out = Uint8List(8);
    out[0] = 0x00;
    out[1] = 0x01; // IPv4
    final xport = port ^ 0x2112;
    out[2] = (xport >> 8) & 0xFF;
    out[3] = xport & 0xFF;
    for (int i = 0; i < 4; i++) {
      out[4 + i] = (int.parse(parts[i]) & 0xFF) ^ _magicBytes[i];
    }
    return out;
  }

  static StunAddress? parseXorAddress(Uint8List bytes) {
    if (bytes.length < 8 || bytes[1] != 0x01) return null;
    final xport = (bytes[2] << 8) | bytes[3];
    final port = xport ^ 0x2112;
    final ip = List<int>.generate(4, (i) => bytes[4 + i] ^ _magicBytes[i])
        .join('.');
    return StunAddress(ip, port);
  }

  static Uint8List buildPacket({
    required int messageType,
    required Uint8List transactionId,
    required List<Uint8List> attributes,
    Uint8List? integrityKey,
    bool addFingerprint = false,
  }) {
    final bodyBuilder = BytesBuilder(copy: false);
    for (final a in attributes) {
      bodyBuilder.add(a);
    }
    var body = bodyBuilder.takeBytes();

    if (integrityKey != null) {
      final totalLenWithMi = body.length + 24;
      final miInput = Uint8List(20 + body.length);
      _writeHeader(miInput, messageType, totalLenWithMi, transactionId);
      miInput.setRange(20, miInput.length, body);
      final hmac = Icam365Crypto.hmacSha1(integrityKey, miInput);
      final next = Uint8List(body.length + 24);
      next.setRange(0, body.length, body);
      next.setRange(body.length, next.length, buildAttr(attrMessageIntegrity, hmac));
      body = next;
    }

    if (addFingerprint) {
      final totalLenWithFp = body.length + 8;
      final fpInput = Uint8List(20 + body.length);
      _writeHeader(fpInput, messageType, totalLenWithFp, transactionId);
      fpInput.setRange(20, fpInput.length, body);
      final crc = Icam365Crypto.crc32Ieee(fpInput) ^ 0x5354554E;
      final fpVal = Uint8List(4);
      ByteData.sublistView(fpVal).setUint32(0, crc & 0xFFFFFFFF, Endian.big);
      final next = Uint8List(body.length + 8);
      next.setRange(0, body.length, body);
      next.setRange(body.length, next.length, buildAttr(attrFingerprint, fpVal));
      body = next;
    }

    final packet = Uint8List(20 + body.length);
    _writeHeader(packet, messageType, body.length, transactionId);
    packet.setRange(20, packet.length, body);
    return packet;
  }

  static void _writeHeader(
    Uint8List out,
    int messageType,
    int bodyLength,
    Uint8List transactionId,
  ) {
    final bd = ByteData.sublistView(out);
    bd.setUint16(0, messageType, Endian.big);
    bd.setUint16(2, bodyLength, Endian.big);
    bd.setUint32(4, magicCookie, Endian.big);
    out.setRange(8, 20, transactionId);
  }

  static ParsedStunPacket? parsePacket(Uint8List packet) {
    if (!isStunPacket(packet)) return null;
    final bd = ByteData.sublistView(packet);
    final mtype = bd.getUint16(0, Endian.big);
    final mlen = bd.getUint16(2, Endian.big);
    final end = (20 + mlen) <= packet.length ? (20 + mlen) : packet.length;
    final tid = Uint8List.fromList(packet.sublist(8, 20));
    final attrs = <int, Uint8List>{};

    int pos = 20;
    while (pos + 4 <= end) {
      final at = bd.getUint16(pos, Endian.big);
      final al = bd.getUint16(pos + 2, Endian.big);
      if (pos + 4 + al > end) break;
      attrs[at] = Uint8List.fromList(packet.sublist(pos + 4, pos + 4 + al));
      pos += 4 + ((al + 3) & ~3);
    }

    return ParsedStunPacket(
      messageType: mtype,
      transactionId: tid,
      attributes: attrs,
    );
  }

  static Uint8List computeLongTermKey({
    required String username,
    required String realm,
    required String password,
  }) {
    return Icam365Crypto.md5Bytes(
      Uint8List.fromList(utf8.encode('$username:$realm:$password')),
    );
  }

  static Uint8List buildAllocateUnauth({Uint8List? transactionId}) {
    return buildPacket(
      messageType: allocateRequest,
      transactionId: transactionId ?? randomTransactionId(),
      attributes: [
        buildAttr(attrRequestedTransport, Uint8List.fromList([0x11, 0, 0, 0])),
      ],
    );
  }

  static Uint8List buildAllocateAuth({
    required String username,
    required String realm,
    required String nonce,
    required Uint8List longTermKey,
    Uint8List? transactionId,
  }) {
    return buildPacket(
      messageType: allocateRequest,
      transactionId: transactionId ?? randomTransactionId(),
      attributes: [
        buildAttr(attrRequestedTransport, Uint8List.fromList([0x11, 0, 0, 0])),
        buildStringAttr(attrUsername, username),
        buildStringAttr(attrRealm, realm),
        buildStringAttr(attrNonce, nonce),
      ],
      integrityKey: longTermKey,
    );
  }

  static Uint8List buildCreatePermission({
    required String peerIp,
    required int peerPort,
    required String username,
    required String realm,
    required String nonce,
    required Uint8List longTermKey,
    Uint8List? transactionId,
  }) {
    return buildPacket(
      messageType: createPermissionRequest,
      transactionId: transactionId ?? randomTransactionId(),
      attributes: [
        buildAttr(attrXorPeerAddress, encodeXorAddress(peerIp, peerPort)),
        buildStringAttr(attrUsername, username),
        buildStringAttr(attrRealm, realm),
        buildStringAttr(attrNonce, nonce),
      ],
      integrityKey: longTermKey,
    );
  }

  static Uint8List buildChannelBind({
    required int channel,
    required String peerIp,
    required int peerPort,
    required String username,
    required String realm,
    required String nonce,
    required Uint8List longTermKey,
    Uint8List? transactionId,
  }) {
    final chBytes = Uint8List(4);
    ByteData.sublistView(chBytes).setUint16(0, channel, Endian.big);
    return buildPacket(
      messageType: channelBindRequest,
      transactionId: transactionId ?? randomTransactionId(),
      attributes: [
        buildAttr(attrChannelNumber, chBytes),
        buildAttr(attrXorPeerAddress, encodeXorAddress(peerIp, peerPort)),
        buildStringAttr(attrUsername, username),
        buildStringAttr(attrRealm, realm),
        buildStringAttr(attrNonce, nonce),
      ],
      integrityKey: longTermKey,
    );
  }

  static Uint8List buildRefreshAuth({
    required int lifetimeSeconds,
    required String username,
    required String realm,
    required String nonce,
    required Uint8List longTermKey,
    Uint8List? transactionId,
  }) {
    final life = Uint8List(4);
    ByteData.sublistView(life).setUint32(0, lifetimeSeconds, Endian.big);
    return buildPacket(
      messageType: refreshRequest,
      transactionId: transactionId ?? randomTransactionId(),
      attributes: [
        buildAttr(attrLifetime, life),
        buildStringAttr(attrUsername, username),
        buildStringAttr(attrRealm, realm),
        buildStringAttr(attrNonce, nonce),
      ],
      integrityKey: longTermKey,
    );
  }

  static Uint8List buildSendIndication({
    required String peerIp,
    required int peerPort,
    required Uint8List data,
    Uint8List? transactionId,
  }) {
    return buildPacket(
      messageType: sendIndication,
      transactionId: transactionId ?? randomTransactionId(),
      attributes: [
        buildAttr(attrXorPeerAddress, encodeXorAddress(peerIp, peerPort)),
        buildAttr(attrData, data),
      ],
    );
  }

  static Uint8List buildChannelData(int channel, Uint8List payload) {
    final pad = (4 - (payload.length % 4)) % 4;
    final out = Uint8List(4 + payload.length + pad);
    final bd = ByteData.sublistView(out);
    bd.setUint16(0, channel, Endian.big);
    bd.setUint16(2, payload.length, Endian.big);
    out.setRange(4, 4 + payload.length, payload);
    return out;
  }

  static Uint8List buildIceBindingRequest({
    required String remoteUfrag,
    required String localUfrag,
    required String remotePwd,
    int priority = 0x6E7D1EFF,
    Uint8List? transactionId,
    Uint8List? tieBreaker,
  }) {
    final prioBytes = Uint8List(4);
    ByteData.sublistView(prioBytes).setUint32(0, priority, Endian.big);
    final tb = tieBreaker ??
        Uint8List.fromList(List<int>.generate(8, (_) => _rng.nextInt(256)));
    return buildPacket(
      messageType: bindingRequest,
      transactionId: transactionId ?? randomTransactionId(),
      attributes: [
        buildStringAttr(attrUsername, '$remoteUfrag:$localUfrag'),
        buildAttr(attrIceControlling, tb),
        buildAttr(attrUseCandidate, Uint8List(0)),
        buildAttr(attrPriority, prioBytes),
      ],
      integrityKey: Uint8List.fromList(utf8.encode(remotePwd)),
      addFingerprint: true,
    );
  }

  static Uint8List buildIceBindingResponse({
    required Uint8List requestTransactionId,
    required String peerIp,
    required int peerPort,
    required String localPwd,
  }) {
    return buildPacket(
      messageType: bindingResponse,
      transactionId: requestTransactionId,
      attributes: [
        buildAttr(attrXorMappedAddress, encodeXorAddress(peerIp, peerPort)),
      ],
      integrityKey: Uint8List.fromList(utf8.encode(localPwd)),
      addFingerprint: true,
    );
  }
}
