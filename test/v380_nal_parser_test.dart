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
      expect(server.keyframeSeq, 0);
      expect(server.rtspUrl, 'rtsp://127.0.0.1:$port/live/2');

      await server.dispose();
    });

    test('hasIdrSlice and hasParameterSets distinguish IDR from P-frames and parameter-only NALs', () {
      final h264SpsOnly = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x67, 0x4D, 0x00, 0x1F,
        0x00, 0x00, 0x00, 0x01, 0x68, 0xEE, 0x3C, 0x80,
      ]);
      final h264PFrame = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x41, 0x9A, 0x22, 0x11,
      ]);
      final h264Idr = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x67, 0x4D, 0x00, 0x1F,
        0x00, 0x00, 0x00, 0x01, 0x68, 0xEE, 0x3C, 0x80,
        0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21,
      ]);

      expect(V380NalParser.hasIdrSlice(h264SpsOnly, VideoCodec.h264), isFalse);
      expect(V380NalParser.hasIdrSlice(h264PFrame, VideoCodec.h264), isFalse);
      expect(V380NalParser.hasIdrSlice(h264Idr, VideoCodec.h264), isTrue);
      expect(V380NalParser.hasParameterSets(h264SpsOnly, VideoCodec.h264), isTrue);
      expect(V380NalParser.hasParameterSets(h264PFrame, VideoCodec.h264), isFalse);

      final h265VpsSpsPps = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x40, 0x01, 0x0C, 0x01,
        0x00, 0x00, 0x00, 0x01, 0x42, 0x01, 0x01, 0x01,
        0x00, 0x00, 0x00, 0x01, 0x44, 0x01, 0xC1, 0x73,
      ]);
      final h265IdrW = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x26, 0x01, 0xAF, 0x09, // type 19
      ]);
      final h265IdrN = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x01, 0x28, 0x01, 0xAF, 0x09, // type 20
      ]);

      expect(V380NalParser.hasIdrSlice(h265VpsSpsPps, VideoCodec.h265), isFalse);
      expect(V380NalParser.hasParameterSets(h265VpsSpsPps, VideoCodec.h265), isTrue);
      expect(V380NalParser.hasIdrSlice(h265IdrW, VideoCodec.h265), isTrue);
      expect(V380NalParser.hasIdrSlice(h265IdrN, VideoCodec.h265), isTrue);
    });

    test('LocalRtspServer increments keyframeSeq only on true IDR frames and gateSessionsForNextKeyframe returns seq', () async {
      final server = LocalRtspServer();
      await server.start();

      // Parameter-sets-only packet: does not increment keyframeSeq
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
          ]),
        ),
      );
      expect(server.keyframeSeq, 0);

      // P-frame: does not increment keyframeSeq
      server.pushVideo(
        FrameData(
          rawType: 0x01,
          frameId: 2,
          frameType: 1,
          frameRate: 15,
          timestamp: 1066,
          codec: VideoCodec.h264,
          payload: Uint8List.fromList([
            0x00, 0x00, 0x00, 0x01, 0x41, 0x9A, 0x22, 0x11,
          ]),
        ),
      );
      expect(server.keyframeSeq, 0);

      // True IDR frame: increments keyframeSeq to 1
      server.pushVideo(
        FrameData(
          rawType: 0x00,
          frameId: 3,
          frameType: 0,
          frameRate: 15,
          timestamp: 1133,
          codec: VideoCodec.h264,
          payload: Uint8List.fromList([
            0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21,
          ]),
        ),
      );
      expect(server.keyframeSeq, 1);
      expect(server.gateSessionsForNextKeyframe(), 1);

      await server.dispose();
    });
  });
}
