import 'dart:typed_data';
import 'package:cctv380_pro/models/frame_data.dart';
import 'package:cctv380_pro/protocol/local_rtsp_server.dart';
import 'package:cctv380_pro/protocol/v380_nal_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('V380NalParser', () {
    test('detectVideoCodec identifies H.264 SPS+PPS+IDR cleanly', () {
      final h264Keyframe = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x67, 0x4D, 0x00, 0x1F, // SPS
        0x00, 0x00, 0x00, 0x01, 0x68, 0xEE, 0x3C, 0x80, // PPS
        0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21, // IDR
      ]);
      expect(
        V380NalParser.detectVideoCodec(h264Keyframe),
        VideoCodec.h264,
      );
    });

    test('detectVideoCodec identifies H.265 VPS+SPS+PPS+IDR without H.264 collision', () {
      final h265Keyframe = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x40, 0x01, 0x0C, 0x01, // VPS (type 32)
        0x00, 0x00, 0x00, 0x01, 0x42, 0x01, 0x01, 0x01, // SPS (type 33; 0x42 & 0x1F == 2)
        0x00, 0x00, 0x00, 0x01, 0x44, 0x01, 0xC1, 0x73, // PPS (type 34)
        0x00, 0x00, 0x00, 0x01, 0x26, 0x01, 0xAF, 0x09, // IDR_W_RADL (type 19; 0x26 & 0x1F == 6)
      ]);
      expect(
        V380NalParser.detectVideoCodec(h265Keyframe),
        VideoCodec.h265,
      );
    });

    test('parseNals extracts 3-byte and 4-byte Annex-B NALUs', () {
      final stream = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00,
        0x00, 0x00, 0x01, 0x68, 0xCE,
        0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x99,
      ]);

      final nals = V380NalParser.parseNals(stream, VideoCodec.h264);
      expect(nals.length, 3);
      expect(nals[0].nalType, 7);
      expect(nals[1].nalType, 8);
      expect(nals[2].nalType, 5);
      expect(nals[2].bytes, equals(Uint8List.fromList([0x65, 0x88, 0x99])));
    });

    test('LocalRtspServer.resetForReconnect increments generation and resets state', () async {
      final server = LocalRtspServer();
      final port = await server.start();
      expect(server.rtspUrl, 'rtsp://127.0.0.1:$port/live/1');
      expect(server.isReady, isFalse);

      server.pushVideo(
        FrameData(
          rawType: 0x00,
          frameId: 1,
          frameType: 0,
          frameRate: 15,
          timestamp: 1000,
          codec: VideoCodec.h264,
          payload: Uint8List.fromList([
            0x00, 0x00, 0x00, 0x01, 0x67, 0x4D, 0x00, 0x1F,
            0x00, 0x00, 0x00, 0x01, 0x68, 0xEE, 0x3C, 0x80,
            0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21,
          ]),
        ),
      );
      expect(server.isReady, isTrue);

      server.resetForReconnect();
      expect(server.isReady, isFalse);
      expect(server.rtspUrl, 'rtsp://127.0.0.1:$port/live/2');

      await server.dispose();
    });
  });
}
