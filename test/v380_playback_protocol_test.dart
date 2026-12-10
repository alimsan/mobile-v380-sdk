import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:cctv380_pro/models/camera_config.dart';
import 'package:cctv380_pro/models/recording_item.dart';
import 'package:cctv380_pro/models/stream_status.dart';
import 'package:cctv380_pro/protocol/byte_utils.dart';
import 'package:cctv380_pro/protocol/v380_crypto.dart';
import 'package:cctv380_pro/protocol/v380_playback_client.dart';
import 'package:cctv380_pro/protocol/v380_playback_isolate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

void _aesEcbDecrypt(Uint8List data, Uint8List key) {
  final engine = AESEngine()..init(false, KeyParameter(key));
  for (int i = 0; i + 16 <= data.length; i += 16) {
    engine.processBlock(data, i, data, i);
  }
}

void main() {
  group('V380Crypto.generateTaggedPassword', () {
    test('produces 7F 6F 5F 64 header and round-trips dual-ECB PKCS7 password', () {
      const secret = 'TestPass123!';
      final tagged = V380Crypto.generateTaggedPassword(secret, random: Random(7));

      expect(tagged.sublist(0, 4), [0x7F, 0x6F, 0x5F, 0x64]);
      final rk = Uint8List.fromList(tagged.sublist(4, 20));
      final ct = Uint8List.fromList(tagged.sublist(20));
      expect(ct.length % 16, 0);

      _aesEcbDecrypt(ct, rk);
      _aesEcbDecrypt(ct, Uint8List.fromList(ascii.encode('macrovideo+*#!^@')));

      final padLen = ct.last;
      expect(padLen, greaterThanOrEqualTo(1));
      expect(padLen, lessThanOrEqualTo(16));
      final plain = ascii.decode(ct.sublist(0, ct.length - padLen));
      expect(plain, secret);
    });
  });

  group('Playback packet builders & parsers', () {
    test('buildRecordSearchPacket builds LAN & Cloud layouts accurately', () {
      final start = DateTime(2026, 12, 11, 0, 0, 0);
      final end = DateTime(2026, 12, 11, 23, 59, 59);

      final lan = V380PlaybackClient.buildRecordSearchPacket(
        deviceId: 88609295,
        port: 8800,
        authTicket: 0x1234,
        start: start,
        end: end,
        useCloudRelay: false,
      );
      expect(lan.length, 256);
      expect(readUint32LE(lan, 0), 361);
      expect(readUint32LE(lan, 4), 88609295);
      expect(readUint32LE(lan, 8), 0x1234);
      expect(readUint16LE(lan, 14), 2026);
      expect(readUint16LE(lan, 16), 12);
      expect(readUint16LE(lan, 18), 11);
      expect(readUint16LE(lan, 40), 23);
      expect(readUint16LE(lan, 42), 59);
      expect(readUint16LE(lan, 44), 59);

      final cloud = V380PlaybackClient.buildRecordSearchPacket(
        deviceId: 88609295,
        port: 8800,
        authTicket: 0x1234,
        start: start,
        end: end,
        useCloudRelay: true,
      );
      expect(cloud.length, 256);
      expect(readUint32LE(cloud, 0), 361);
      expect(readUint32LE(cloud, 4), 1072);
      expect(ascii.decode(cloud.sublist(8, 27)), '88609295.nvdvr.net\x00');
      expect(readUint32LE(cloud, 58), 8800);
      expect(readUint32LE(cloud, 62), 88609295);
      expect(readUint32LE(cloud, 66), 0x1234);
      expect(readUint16LE(cloud, 72), 2026);
      expect(readUint16LE(cloud, 98), 23);
    });

    test('parseRecordListPage decodes 13-byte entries and stops on fileId=0', () {
      final resp = Uint8List(512);
      writeUint32LE(resp, 0, 462);
      writeUint16LE(resp, 4, 12);
      writeUint16LE(resp, 6, 2);

      final t1Start = DateTime.utc(2026, 12, 11, 1, 32, 1).millisecondsSinceEpoch ~/ 1000;
      final t1End = DateTime.utc(2026, 12, 11, 1, 35, 53).millisecondsSinceEpoch ~/ 1000;
      writeUint32LE(resp, 8, 0x6B1AE211);
      resp[12] = 1;
      writeUint32LE(resp, 13, t1Start);
      writeUint32LE(resp, 17, t1End);

      final t2Start = DateTime.utc(2026, 12, 11, 1, 35, 48).millisecondsSinceEpoch ~/ 1000;
      final t2End = DateTime.utc(2026, 12, 11, 1, 37, 48).millisecondsSinceEpoch ~/ 1000;
      writeUint32LE(resp, 21, 0x6B1AE2F4);
      resp[25] = 3;
      writeUint32LE(resp, 26, t2Start);
      writeUint32LE(resp, 30, t2End);

      final items = V380PlaybackClient.parseRecordListPage(resp);
      expect(items.length, 2);
      expect(items[0].fileId, 0x6B1AE211);
      expect(items[0].recordType, RecordingType.continuous);
      expect(items[0].startTime, DateTime(2026, 12, 11, 1, 32, 1));
      expect(items[0].duration.inSeconds, 232);

      expect(items[1].fileId, 0x6B1AE2F4);
      expect(items[1].isAlarm, isTrue);
      expect(items[1].duration.inSeconds, 120);
    });

    test('buildPlaybackOpenPacket, buildPlaybackControlPacket, buildPlaybackStopPacket, and buildFormatSdPacket match wire format', () {
      final target = DateTime(2026, 12, 11, 1, 33, 5);
      final openLan = V380PlaybackClient.buildPlaybackOpenPacket(
        deviceId: 88609295,
        port: 8800,
        authTicket: 0x8F00,
        fileId: 0x6B1AE211,
        startTime: target,
        useCloudRelay: false,
      );
      expect(readUint32LE(openLan, 0), 363);
      expect(readUint32LE(openLan, 12), 0x6B1AE211);
      expect(readUint16LE(openLan, 16), 2026);
      expect(openLan[18], 12);
      expect(openLan[19], 11);
      expect(openLan[20], 1);
      expect(openLan[21], 33);
      expect(openLan[22], 5);
      expect(openLan[23], 1);

      final ack = V380PlaybackClient.buildPlaybackControlPacket(
        action: 2,
        fileId: 0x6B1AE211,
        window: 200,
        framesReceived: 69,
        chunksReceived: 201,
      );
      expect(readUint32LE(ack, 0), 364);
      expect(readUint16LE(ack, 4), 2);
      expect(readUint16LE(ack, 6), 200);
      expect(readUint32LE(ack, 8), 69);
      expect(readUint32LE(ack, 12), 0x6B1AE211);
      expect(readUint32LE(ack, 23), 201);

      final stop = V380PlaybackClient.buildPlaybackStopPacket();
      expect(stop.length, 16);
      expect(readUint32LE(stop, 0), 1008);

      final fmtLan = V380PlaybackClient.buildFormatSdPacket(
        deviceId: 88609295,
        port: 8800,
        authTicket: 0x3876,
        useCloudRelay: false,
      );
      expect(readUint32LE(fmtLan, 0), 341);
      expect(readUint32LE(fmtLan, 4), 88609295);
      expect(fmtLan[8], 1);
      expect(readUint32LE(fmtLan, 9), 0x3876);
    });

    test('parseDeviceInfoTlv decodes SD card capacity, firmware, and camera clock', () {
      final b = BytesBuilder();
      // TLV tag 0x02: SD card info
      final sdVal = Uint8List(14);
      sdVal[0] = 0x0A;
      sdVal[1] = 1; // hasSdCard
      writeUint32LE(sdVal, 2, 30420);
      writeUint32LE(sdVal, 6, 15000);
      sdVal[10] = 1; // autoRecord
      sdVal[11] = 1; // alarmRecord
      sdVal[12] = 1; // audioRecord
      b.add([0xF1, 1, 0x02, sdVal.length, 0]);
      b.add(sdVal);

      // TLV tag 0x04: firmware
      final fw = ascii.encode('AppEV3L_V2_V1.0.1.5\x00');
      b.add([0xF1, 3, 0x04, fw.length, 0]);
      b.add(fw);

      // TLV tag 0x06: clock
      final clk = ascii.encode('2026-12-11 01:17:10\x00');
      b.add([0xF1, 5, 0x06, 4 + clk.length, 0, 2, 1, 8, 0]);
      b.add(clk);
      b.addByte(0xFF);

      final info = V380PlaybackClient.parseDeviceInfoTlv(b.toBytes());
      expect(info.hasSdCard, isTrue);
      expect(info.totalMb, 30420);
      expect(info.freeMb, 15000);
      expect(info.usedMb, 15420);
      expect(info.autoRecord, isTrue);
      expect(info.alarmRecord, isTrue);
      expect(info.audioRecord, isTrue);
      expect(info.firmwareVersion, 'AppEV3L_V2_V1.0.1.5');
      expect(info.cameraClock, '2026-12-11 01:17:10');
    });
  });

  group('V380PlaybackStreamAssembler', () {
    test('skips keepalives and reassembles fragmented 0x7F chunks into video & audio frames', () {
      final innerBuilder = BytesBuilder();

      void addInnerFrame({
        required int frameId,
        required int mediaType,
        required int width,
        required int height,
        required int tsMs,
        required List<int> payload,
      }) {
        final hdr = Uint8List(22);
        writeUint32LE(hdr, 0, frameId);
        writeUint16LE(hdr, 4, mediaType);
        writeUint16LE(hdr, 6, width);
        writeUint16LE(hdr, 8, height);
        hdr.buffer.asByteData().setUint64(10, tsMs, Endian.little);
        writeUint32LE(hdr, 18, payload.length);
        innerBuilder.add(hdr);
        innerBuilder.add(payload);
      }

      addInnerFrame(
        frameId: 1,
        mediaType: 40,
        width: 1920,
        height: 2160,
        tsMs: 1796950837000,
        payload: List<int>.filled(64, 0xAA),
      );
      addInnerFrame(
        frameId: 2,
        mediaType: 22,
        width: 0,
        height: 0,
        tsMs: 1796950837020,
        payload: List<int>.filled(256, 0x55),
      );
      addInnerFrame(
        frameId: 3,
        mediaType: 41,
        width: 1920,
        height: 2160,
        tsMs: 1796950837040,
        payload: List<int>.filled(32, 0xCC),
      );

      final innerBytes = innerBuilder.toBytes();
      final wire = BytesBuilder();
      // Leading cmd 111 keepalive (8B)
      wire.add([0x6F, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);

      int seq = 0;
      for (int off = 0; off < innerBytes.length; off += 100) {
        final end = (off + 100 < innerBytes.length) ? off + 100 : innerBytes.length;
        final slice = innerBytes.sublist(off, end);
        final hdr = Uint8List(8);
        hdr[0] = 0x7F;
        hdr[1] = 0x00;
        writeUint16LE(hdr, 2, seq++);
        writeUint32LE(hdr, 4, slice.length);
        wire.add(hdr);
        wire.add(slice);
        // Inject cmd 2000 16B keepalive mid-stream
        if (seq == 2) {
          final ka = Uint8List(16);
          writeUint32LE(ka, 0, 2000);
          wire.add(ka);
        }
      }

      final wireBytes = wire.toBytes();
      final assembler = V380PlaybackStreamAssembler();
      final parsed = <V380PlaybackFrame>[];
      // Feed in uneven TCP fragments of 17 bytes
      for (int i = 0; i < wireBytes.length; i += 17) {
        final end = (i + 17 < wireBytes.length) ? i + 17 : wireBytes.length;
        parsed.addAll(assembler.addBytes(Uint8List.fromList(wireBytes.sublist(i, end))));
      }

      expect(assembler.chunksReceived, seq);
      expect(parsed.length, 3);
      expect(parsed[0].isKeyframe, isTrue);
      expect(parsed[0].payload.length, 64);
      expect(parsed[1].isAudio, isTrue);
      expect(parsed[1].payload.length, 256);
      expect(parsed[2].mediaType, 41);
      expect(parsed[2].payload.length, 32);
    });
  });

  group('V380PlaybackClient loopback integration (127.0.0.1)', () {
    late ServerSocket server;
    late int port;
    int formatRequests = 0;

    setUp(() async {
      formatRequests = 0;
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;

      server.listen((sock) {
        final buf = <int>[];
        sock.listen((data) {
          buf.addAll(data);
          while (buf.length >= 4) {
            final u = Uint8List.fromList(buf);
            final cmd = readUint32LE(u, 0);
            if (cmd == 361 && buf.length >= 256) {
              buf.removeRange(0, 256);
              // Prepend 32B keepalive cmd 2000 before 461
              final ka = Uint8List(32);
              writeUint32LE(ka, 0, 2000);
              writeUint32LE(ka, 16, 2000);
              sock.add(ka);
              final r461 = Uint8List(32);
              writeUint32LE(r461, 0, 461);
              writeUint32LE(r461, 4, 1);
              sock.add(r461);
            } else if (cmd == 362 && buf.length >= 32) {
              final pg = readUint32LE(u, 4);
              buf.removeRange(0, 32);
              // Prepend 512B keepalive cmd 2000 before 462
              final ka = Uint8List(512);
              for (int k = 0; k < 512; k += 16) {
                writeUint32LE(ka, k, 2000);
              }
              sock.add(ka);
              final r462 = Uint8List(512);
              writeUint32LE(r462, 0, 462);
              writeUint16LE(r462, 4, 12);
              final countOnPage = pg == 0 ? 38 : (pg == 1 ? 2 : 0);
              writeUint16LE(r462, 6, countOnPage);
              final baseEpoch =
                  DateTime.utc(2026, 12, 11, 0, 0, 0).millisecondsSinceEpoch ~/
                      1000;
              for (int i = 0; i < countOnPage; i++) {
                final off = 8 + i * 13;
                final seqId = pg * 38 + i + 1;
                writeUint32LE(r462, off, 0x6B1A0000 + seqId);
                r462[off + 4] = seqId.isEven ? 3 : 1;
                writeUint32LE(r462, off + 5, baseEpoch + seqId * 300);
                writeUint32LE(r462, off + 9, baseEpoch + seqId * 300 + 240);
              }
              sock.add(r462);
            } else if (cmd == 365 && buf.length >= 256) {
              buf.removeRange(0, 256);
              final ka = Uint8List(16);
              writeUint32LE(ka, 0, 2000);
              sock.add(ka);
              final hdr = Uint8List(12);
              writeUint32LE(hdr, 0, 465);
              writeUint32LE(hdr, 4, 1001);
              sock.add(hdr);

              final sdVal = Uint8List(14);
              sdVal[1] = 1;
              writeUint32LE(sdVal, 2, 60000);
              writeUint32LE(sdVal, 6, 45000);
              sock.add([0xF1, 1, 0x02, sdVal.length, 0]);
              sock.add(sdVal);
              sock.add([0xFF]);
            } else if (cmd == 341 && buf.length >= 256) {
              formatRequests++;
              buf.removeRange(0, 256);
              final r441 = Uint8List(32);
              writeUint32LE(r441, 0, 441);
              writeUint32LE(r441, 4, 1001);
              sock.add(r441);
            } else {
              break;
            }
          }
        });
      });
    });

    tearDown(() async {
      await server.close();
    });

    test('fetchRecordings skips cmd 2000 keepalives and fetches multi-page results', () async {
      final ep = V380PlaybackEndpoint(
        ip: '127.0.0.1',
        port: port,
        deviceVersion: 31,
        authTicket: 0x3876,
        sessionId: 1,
        useCloudRelay: true,
        activeRoute: ActiveRoute.cloudRelay,
      );
      const cfg = CameraConfig(
        id: 'mock_cam',
        name: 'Mock Cam',
        ip: '127.0.0.1',
        deviceId: 88609295,
      );

      final res = await V380PlaybackClient.fetchRecordings(
        cfg,
        DateTime(2026, 12, 11),
        cachedEndpoint: ep,
      );
      expect(res.error, isNull);
      expect(res.items.length, 40);
      expect(res.items.first.fileId, 0x6B1A0001);
      expect(res.items.last.fileId, 0x6B1A0028);

      final sd = await V380PlaybackClient.fetchSdCardInfo(cfg, cachedEndpoint: ep);
      expect(sd.error, isNull);
      expect(sd.info, isNotNull);
      expect(sd.info!.hasSdCard, isTrue);
      expect(sd.info!.totalMb, 60000);
      expect(sd.info!.freeMb, 45000);

      final fmt = await V380PlaybackClient.formatSdCard(cfg, cachedEndpoint: ep);
      expect(fmt.success, isTrue);
      expect(formatRequests, 1);
    });
  });

  group('V380PlaybackIsolate loopback integration', () {
    test('streams 363 -> 463 -> 364 -> 0x7F chunks cleanly without Bad state', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close());

      server.listen((sock) {
        final buf = <int>[];
        sock.listen((data) {
          buf.addAll(data);
          while (buf.length >= 4) {
            final u = Uint8List.fromList(buf);
            final cmd = readUint32LE(u, 0);
            if (cmd == 363 && buf.length >= 256) {
              buf.removeRange(0, 256);
              final r463 = Uint8List(64);
              writeUint32LE(r463, 0, 463);
              writeUint32LE(r463, 4, 1000);
              writeUint32LE(r463, 8, 0x6B1AE211);
              writeUint16LE(r463, 14, 1920);
              writeUint16LE(r463, 16, 1080);
              sock.add(r463);
            } else if (cmd == 364 && buf.length >= 32) {
              final action = readUint16LE(u, 4);
              buf.removeRange(0, 32);
              if (action == 1) {
                // Sample H.264 Annex-B SPS + PPS + IDR NALs
                final h264Idr = <int>[
                  0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00, 0x1F, 0x9A, 0x74,
                  0x00, 0x00, 0x00, 0x01, 0x68, 0xCE, 0x3C, 0x80,
                  0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21, 0xA0,
                ];
                final hdr = Uint8List(22);
                writeUint32LE(hdr, 0, 1);
                writeUint16LE(hdr, 4, 40);
                writeUint16LE(hdr, 6, 1920);
                writeUint16LE(hdr, 8, 1080);
                hdr.buffer.asByteData().setUint64(10, 1796950837000, Endian.little);
                writeUint32LE(hdr, 18, h264Idr.length);

                final inner = Uint8List(22 + h264Idr.length);
                inner.setRange(0, 22, hdr);
                inner.setRange(22, inner.length, h264Idr);

                final chunkHdr = Uint8List(8);
                chunkHdr[0] = 0x7F;
                chunkHdr[1] = 0x00;
                writeUint16LE(chunkHdr, 2, 0);
                writeUint32LE(chunkHdr, 4, inner.length);

                sock.add(chunkHdr);
                sock.add(inner);
              }
            } else if (cmd == 1008 && buf.length >= 16) {
              buf.removeRange(0, 16);
              sock.destroy();
            } else {
              break;
            }
          }
        });
      });

      final isolate = V380PlaybackIsolate();
      addTearDown(() => isolate.dispose());

      final statuses = <PlaybackStatus>[];
      final sub = isolate.statusStream.listen(statuses.add);
      addTearDown(() => sub.cancel());

      const cfg = CameraConfig(
        id: 'mock_pb_iso',
        name: 'Mock Isolate',
        ip: '127.0.0.1',
        deviceId: 88609295,
      );
      final ep = V380PlaybackEndpoint(
        ip: '127.0.0.1',
        port: server.port,
        deviceVersion: 20, // unencrypted test payload
        authTicket: 0x3876,
        sessionId: 1,
        useCloudRelay: false,
        activeRoute: ActiveRoute.lan,
      );
      final item = RecordingItem(
        fileId: 0x6B1AE211,
        recordType: RecordingType.continuous,
        startTime: DateTime(2026, 12, 11, 1, 32, 1),
        endTime: DateTime(2026, 12, 11, 1, 35, 53),
      );

      await isolate.start(cfg, item, endpoint: ep);

      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (DateTime.now().isBefore(deadline)) {
        if (statuses.any((s) =>
            s.phase == PlaybackPhase.buffering || s.phase == PlaybackPhase.error)) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(
        statuses.where((s) => s.phase == PlaybackPhase.error),
        isEmpty,
      );
      final ready = statuses.firstWhere(
        (s) => s.phase == PlaybackPhase.buffering,
      );
      expect(ready.rtspUrl, isNotNull);
      expect(ready.rtspUrl, startsWith('rtsp://127.0.0.1:'));
    });
  });
}
