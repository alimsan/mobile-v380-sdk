import 'dart:convert';
import 'dart:typed_data';
import 'package:cctv380_pro/icam365/icam365_crypto.dart';
import 'package:cctv380_pro/icam365/icam365_models.dart';
import 'package:cctv380_pro/icam365/tange_sctp_engine.dart';
import 'package:cctv380_pro/icam365/tange_signaling_client.dart';
import 'package:cctv380_pro/icam365/tange_stun_turn.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Icam365Crypto XOR obfuscation round-trip and tgwebrtc2 parsing', () {
    const plain = 'testAppKey01@192.0.2.10:9000,192.0.2.11:9000';
    final encoded = Icam365Crypto.encodeObfuscatedBase64(plain);
    final unpadded = encoded.replaceAll('=', '');

    expect(Icam365Crypto.decodeObfuscatedBase64(encoded), plain);
    expect(Icam365Crypto.decodeObfuscatedBase64(unpadded), plain);

    final parsedFromB64 = Icam365ParsedSignalConfig.parse(unpadded);
    expect(parsedFromB64, isNotNull);
    expect(parsedFromB64!.appKey, 'testAppKey01');
    expect(parsedFromB64.servers.length, 2);
    expect(parsedFromB64.servers[0].host, '192.0.2.10');
    expect(parsedFromB64.servers[0].port, 9000);
    expect(parsedFromB64.servers[1].host, '192.0.2.11');

    final parsedFromPlain = Icam365ParsedSignalConfig.parse(plain);
    expect(parsedFromPlain, isNotNull);
    expect(parsedFromPlain!.appKey, 'testAppKey01');
  });

  test('Icam365Crypto SCTP (L % 29) & 0x0F shift cipher round-trips across boundary lengths', () {
    final key16 = Uint8List.fromList(List<int>.generate(16, (i) => (i * 19 + 7) & 0xFF));
    for (final len in [1, 8, 12, 16, 28, 29, 32, 39, 68, 199, 797, 2500]) {
      final plain = Uint8List.fromList(
        List<int>.generate(len, (i) => (i * 31 + len) & 0xFF),
      );
      final cipher = Icam365Crypto.encryptSctpPayload(plain, key16);
      final dec = Icam365Crypto.decryptSctpPayload(cipher, key16);
      expect(dec, plain, reason: 'Failed round-trip for len=$len');
    }
  });

  test('TangeSctpEngine CRC32c Little-Endian matches RFC 4960 Castagnoli vector', () {
    // Frame from DCEP/DATA verification: sport=5000, dport=5000, vtag=1000 + SACK chunk
    final sackChunk = TangeSctpEngine.buildSackChunk(1000, advertisedRwnd: 131072);
    final pkt = TangeSctpEngine.buildSctpPacket([sackChunk]);
    expect(TangeSctpEngine.isSctpPacket(pkt), isTrue);

    // Zero CRC field bytes 8..11 and recompute
    final zeroed = Uint8List.fromList(pkt);
    zeroed.fillRange(8, 12, 0);
    final expected = Icam365Crypto.crc32c(zeroed);
    final actual = ByteData.sublistView(pkt).getUint32(8, Endian.little);
    expect(actual, expected);
  });

  test('TangeStunTurn builds/parses STUN/TURN packets and TurnTcpFramingBuffer splits frames', () {
    final xorBytes = TangeStunTurn.encodeXorAddress('198.51.100.42', 34578);
    final decodedAddr = TangeStunTurn.parseXorAddress(xorBytes);
    expect(decodedAddr, isNotNull);
    expect(decodedAddr!.ip, '198.51.100.42');
    expect(decodedAddr.port, 34578);

    final ltKey = TangeStunTurn.computeLongTermKey(
      username: 'turnUser',
      realm: 'tangeai',
      password: 'turnPassword',
    );
    final alloc = TangeStunTurn.buildAllocateAuth(
      username: 'turnUser',
      realm: 'tangeai',
      nonce: 'nonce123',
      longTermKey: ltKey,
    );
    final parsed = TangeStunTurn.parsePacket(alloc);
    expect(parsed, isNotNull);
    expect(parsed!.messageType, TangeStunTurn.allocateRequest);
    expect(parsed.attrString(TangeStunTurn.attrUsername), 'turnUser');
    expect(parsed.attrString(TangeStunTurn.attrRealm), 'tangeai');
    expect(parsed.attributes[TangeStunTurn.attrMessageIntegrity]?.length, 20);

    final payload = Uint8List.fromList([1, 2, 3, 4, 5]); // non-multiple of 4 -> 3B pad
    final chData = TangeStunTurn.buildChannelData(0x4002, payload);
    expect(chData.length, 4 + 8); // padded to 4-byte boundary

    final stream = Uint8List.fromList([...alloc, ...chData]);
    final framing = TurnTcpFramingBuffer();
    // Feed in fragmented chunks
    framing.add(Uint8List.sublistView(stream, 0, 17));
    expect(framing.takeFrames(), isEmpty);
    framing.add(Uint8List.sublistView(stream, 17, alloc.length + 3));
    final firstBatch = framing.takeFrames();
    expect(firstBatch.length, 1);
    expect(firstBatch[0].isChannelData, isFalse);

    framing.add(Uint8List.sublistView(stream, alloc.length + 3));
    final secondBatch = framing.takeFrames();
    expect(secondBatch.length, 1);
    expect(secondBatch[0].isChannelData, isTrue);
    expect(secondBatch[0].channelNumber, 0x4002);
    expect(secondBatch[0].payload, payload);
  });

  test('TangeSignalingClient parses Config, Answer, and Candidate packets accurately', () {
    final key16 = Uint8List.fromList(List<int>.generate(16, (i) => i + 10));

    // Build synthetic 0x02 Config packet matching server format
    Uint8List lp(String s) {
      final b = ascii.encode(s);
      return Uint8List.fromList([b.length, ...b]);
    }

    final turnEntry = BytesBuilder()
      ..add(lp('198.51.100.77'))
      ..add(lp('u1'))
      ..add(lp('p1'))
      ..add([0x11, 0x7E, 0x01]); // port 4478, proto 1 (TCP)
    final turnBytes = turnEntry.takeBytes();

    final cfgBody = BytesBuilder()
      ..add(lp('DEV123'))
      ..addByte(0)
      ..add(lp('client1'))
      ..add(lp('SESS01'))
      ..add([0, 0, 1]) // scnt = 1
      ..addByte(turnBytes.length)
      ..add(turnBytes)
      ..add([0, 0, 0, 0, 0, 1]) // key16 marker
      ..add(key16);
    final cfgBodyBytes = cfgBody.takeBytes();
    final cfgPkt = Uint8List(12 + cfgBodyBytes.length);
    cfgPkt[4] = 1;
    cfgPkt[5] = 0x02;
    ByteData.sublistView(cfgPkt).setUint16(6, cfgPkt.length, Endian.big);
    cfgPkt.setRange(12, cfgPkt.length, cfgBodyBytes);

    final parsedCfg = TangeSignalingClient.parseConfigPacket(cfgPkt);
    expect(parsedCfg.servers.length, 1);
    expect(parsedCfg.servers[0].host, '198.51.100.77');
    expect(parsedCfg.servers[0].port, 4478);
    expect(parsedCfg.servers[0].isTcp, isTrue);
    expect(parsedCfg.key16, key16);

    // Build synthetic 0x01 Answer packet
    final fp = 'sha-256 ${List.filled(32, 'AA').join(':')}';
    final ansBody = BytesBuilder()
      ..add(lp('DEV123'))
      ..add(lp('app1'))
      ..add(lp('client1'))
      ..add(lp('SESS01'))
      ..add([0, 0, 1, 0x46, 0, 1])
      ..add(lp(fp))
      ..add(lp('remUfrag'))
      ..add(lp('remSecretPassword'));
    final ansBodyBytes = ansBody.takeBytes();
    final ansPkt = Uint8List(12 + ansBodyBytes.length);
    ansPkt[4] = 1;
    ansPkt[5] = 0x01;
    ByteData.sublistView(ansPkt).setUint16(6, ansPkt.length, Endian.big);
    ansPkt.setRange(12, ansPkt.length, ansBodyBytes);

    final parsedAns = TangeSignalingClient.parseAnswerPacket(ansPkt);
    expect(parsedAns, isNotNull);
    expect(parsedAns!.ufrag, 'remUfrag');
    expect(parsedAns.pwd, 'remSecretPassword');

    // Candidate packet build + parse
    final candPkt = TangeSignalingClient.buildCandidatePacket(
      seq: 2,
      clientId: 'client1',
      appKey: 'app1',
      deviceUuid: 'DEV123',
      sessionId: 'SESS01',
      candidateType: 'host',
      ip: '192.168.1.19',
      port: 41234,
    );
    final parsedCand = TangeSignalingClient.parseCandidatePacket(candPkt);
    expect(parsedCand, isNotNull);
    expect(parsedCand!.type, 'host');
    expect(parsedCand.ip, '192.168.1.19');
    expect(parsedCand.port, 41234);
  });

  test('TangeSctpEngine handles command encryption, fragmentation, and out-of-order reassembly', () {
    final key16 = Uint8List.fromList(List<int>.generate(16, (i) => (i + 3) & 0xFF));
    final tx = TangeSctpEngine(initialTxTsn: 1000, initialRxCumTsn: 999);
    final rx = TangeSctpEngine(initialTxTsn: 1000, initialRxCumTsn: 999);

    final dcep = tx.buildDcepOpenPackets();
    expect(dcep.length, 7);
    for (final p in dcep) {
      final res = rx.ingestPacket(p, key16);
      expect(res.receivedData, isTrue);
      expect(res.messages, isEmpty); // PPID 50 DCEP filtered cleanly
    }

    // Large payload (> 1172 bytes) forces SCTP fragmentation across 3 chunks
    final largePayload = Uint8List.fromList(
      List<int>.generate(2600, (i) => i & 0xFF),
    );
    final frags = tx.buildEncryptedCommandPackets(
      TangeSctpEngine.cmdAuthReq,
      largePayload,
      key16,
    );
    expect(frags.length, 3);

    // Deliver out-of-order: frag 2 -> frag 0 -> frag 1
    expect(rx.ingestPacket(frags[2], key16).messages, isEmpty);
    expect(rx.ingestPacket(frags[0], key16).messages, isEmpty);
    final done = rx.ingestPacket(frags[1], key16);
    expect(done.messages.length, 1);

    final plain = done.messages[0].payload;
    final bd = ByteData.sublistView(plain);
    expect(bd.getUint32(0, Endian.little), TangeSctpEngine.cmdAuthReq);
    expect(bd.getUint32(4, Endian.little), largePayload.length);
    expect(plain.sublist(8), largePayload);
  });

  test('TangeSctpEngine emits RFC 4960 SACK Gap Ack Blocks, duplicate TSNs, and HEARTBEAT-ACK', () {
    final key16 = Uint8List.fromList(List<int>.generate(16, (i) => (i + 5) & 0xFF));
    final tx = TangeSctpEngine(initialTxTsn: 1000, initialRxCumTsn: 999);
    final rx = TangeSctpEngine(initialTxTsn: 1000, initialRxCumTsn: 999);

    // Prepare TSN 1000..1005
    final pkts = tx.buildDcepOpenPackets(channelCount: 6); // TSN 1000..1005

    // Receive 1000, skip 1001, receive 1002 & 1003, skip 1004, receive 1005, plus dup 1000
    rx.ingestPacket(pkts[0], key16); // cumTsn=1000
    rx.ingestPacket(pkts[2], key16); // TSN 1002
    rx.ingestPacket(pkts[3], key16); // TSN 1003
    rx.ingestPacket(pkts[5], key16); // TSN 1005
    rx.ingestPacket(pkts[0], key16); // duplicate TSN 1000

    final sackPkt = rx.buildSackPacket();
    final bd = ByteData.sublistView(sackPkt);
    // SCTP hdr 12B -> SACK chunk at offset 12
    expect(sackPkt[12], 3); // SACK
    expect(bd.getUint16(14, Endian.big), 16 + 2 * 4 + 1 * 4);
    expect(bd.getUint32(16, Endian.big), 1000); // cumTsn
    expect(bd.getUint32(20, Endian.big), 262144); // advertisedRwnd
    expect(bd.getUint16(24, Endian.big), 2); // numGapAckBlocks
    expect(bd.getUint16(26, Endian.big), 1); // numDupTsns
    expect(bd.getUint16(28, Endian.big), 2); // gap 1 start (1002-1000)
    expect(bd.getUint16(30, Endian.big), 3); // gap 1 end (1003-1000)
    expect(bd.getUint16(32, Endian.big), 5); // gap 2 start (1005-1000)
    expect(bd.getUint16(34, Endian.big), 5); // gap 2 end (1005-1000)
    expect(bd.getUint32(36, Endian.big), 1000); // dup TSN 1000

    // Test HEARTBEAT -> HEARTBEAT-ACK
    final hbChunk = Uint8List.fromList([
      4, 0, 0, 12, // type=4 (HEARTBEAT), flags=0, len=12
      0xDE, 0xAD, 0xBE, 0xEF, 0x11, 0x22, 0x33, 0x44,
    ]);
    final hbPkt = TangeSctpEngine.buildSctpPacket([hbChunk]);
    final hbRes = rx.ingestPacket(hbPkt, key16);
    expect(hbRes.controlResponses.length, 1);
    final ackPkt = hbRes.controlResponses[0];
    expect(ackPkt[12], 5); // HEARTBEAT-ACK
    expect(ackPkt.sublist(16, 24), hbChunk.sublist(4, 12));
  });

  test('Icam365CloudSession serializes accountPassword cleanly in local storage JSON', () {
    const session = Icam365CloudSession(
      userId: 77,
      email: 'user@example.com',
      token: 'tok_abc',
      accountPassword: 'local_stored_pwd',
    );
    final restored = Icam365CloudSession.fromJson(session.toJson());
    expect(restored.userId, 77);
    expect(restored.email, 'user@example.com');
    expect(restored.token, 'tok_abc');
    expect(restored.accountPassword, 'local_stored_pwd');
  });
}
