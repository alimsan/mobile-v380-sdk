import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cctv380_pro/models/frame_data.dart';
import 'package:cctv380_pro/protocol/local_rtsp_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Uint8List makeHevcIdr({int widthTag = 1}) {
    return Uint8List.fromList([
      0x00, 0x00, 0x00, 0x01, 0x40, 0x01, 0x0C, widthTag, // VPS (type 32)
      0x00, 0x00, 0x00, 0x01, 0x42, 0x01, 0x01, widthTag, // SPS (type 33)
      0x00, 0x00, 0x00, 0x01, 0x44, 0x01, 0xC0, widthTag, // PPS (type 34)
      0x00, 0x00, 0x00, 0x01, 0x26, 0x01, 0xAC, 0x15, // IDR_W_RADL (type 19)
    ]);
  }

  Uint8List makeHevcPFrame(int tag) {
    return Uint8List.fromList([
      0x00, 0x00, 0x00, 0x01, 0x02, 0x01, 0xD0, tag, // TRAIL_R (type 1)
    ]);
  }

  test('LocalRtspServer omits audio in SDP when includeAudioInSdp is false and updates param sets on SD->HD transition', () async {
    final server = LocalRtspServer(includeAudioInSdp: false);
    await server.start();
    addTearDown(server.dispose);

    server.pushVideo(
      FrameData(
        rawType: 0,
        frameId: 1,
        frameType: 0,
        frameRate: 15,
        timestamp: 1000,
        codec: VideoCodec.h265,
        payload: makeHevcIdr(widthTag: 0x11),
      ),
    );
    final sdpSd = server.buildSdp();
    expect(sdpSd.contains('a=rtpmap:96 H265/90000'), isTrue);
    expect(sdpSd.contains('m=audio'), isFalse);

    // Push a new HD IDR keyframe with different VPS/SPS/PPS bytes
    server.pushVideo(
      FrameData(
        rawType: 0,
        frameId: 2,
        frameType: 0,
        frameRate: 15,
        timestamp: 2000,
        codec: VideoCodec.h265,
        payload: makeHevcIdr(widthTag: 0x22),
      ),
    );
    final sdpHd = server.buildSdp();
    expect(sdpHd, isNot(sdpSd));
  });

  test('LocalRtspServer replays full GOP burst (IDR + P-frames) immediately on RTSP PLAY', () async {
    final server = LocalRtspServer(includeAudioInSdp: false);
    await server.start();
    addTearDown(server.dispose);

    server.pushVideo(
      FrameData(
        rawType: 0,
        frameId: 1,
        frameType: 0,
        frameRate: 15,
        timestamp: 1000,
        codec: VideoCodec.h265,
        payload: makeHevcIdr(widthTag: 0x11),
      ),
    );
    server.pushVideo(
      FrameData(
        rawType: 1,
        frameId: 2,
        frameType: 1,
        frameRate: 15,
        timestamp: 1080,
        codec: VideoCodec.h265,
        payload: makeHevcPFrame(0x33),
      ),
    );
    server.pushVideo(
      FrameData(
        rawType: 1,
        frameId: 3,
        frameType: 1,
        frameRate: 15,
        timestamp: 1160,
        codec: VideoCodec.h265,
        payload: makeHevcPFrame(0x44),
      ),
    );

    final sock = await Socket.connect('127.0.0.1', server.port);
    addTearDown(sock.destroy);

    final rx = <int>[];
    final done = Completer<void>();
    sock.listen((data) {
      rx.addAll(data);
      // Expect RTSP PLAY 200 OK + interleaved RTP packets for IDR (4 NALs) + 2 P-frames = 6 RTP frames
      int rtpCount = 0;
      int i = 0;
      while (i + 4 <= rx.length) {
        if (rx[i] == 0x24) {
          final rlen = (rx[i + 2] << 8) | rx[i + 3];
          if (i + 4 + rlen <= rx.length) {
            rtpCount++;
            i += 4 + rlen;
            continue;
          }
          break;
        }
        i++;
      }
      if (rtpCount >= 6 && !done.isCompleted) {
        done.complete();
      }
    });

    final url = server.rtspUrl;
    sock.add(
      ascii.encode(
        'DESCRIBE $url RTSP/1.0\r\nCSeq: 1\r\n\r\n'
        'SETUP $url/trackID=0 RTSP/1.0\r\nCSeq: 2\r\nTransport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n\r\n'
        'PLAY $url RTSP/1.0\r\nCSeq: 3\r\nSession: 1\r\n\r\n',
      ),
    );
    await done.future.timeout(const Duration(seconds: 3));

    final rawStr = latin1.decode(rx);
    expect(rawStr.contains('RTSP/1.0 200 OK'), isTrue);
    expect(rawStr.contains('trackID=1'), isFalse);
  });

  test('LocalRtspServer exposes cachedSps and advances RTSP generation cleanly on resetForReconnect', () async {
    final server = LocalRtspServer(includeAudioInSdp: false);
    await server.start();
    addTearDown(server.dispose);

    expect(server.cachedSps, isNull);
    final urlGen1 = server.rtspUrl;
    expect(urlGen1.endsWith('/live/1'), isTrue);

    server.pushVideo(
      FrameData(
        rawType: 0,
        frameId: 1,
        frameType: 0,
        frameRate: 15,
        timestamp: 1000,
        codec: VideoCodec.h265,
        payload: makeHevcIdr(widthTag: 0x11),
      ),
    );
    final spsGen1 = server.cachedSps;
    expect(spsGen1, isNotNull);
    expect(spsGen1, equals([0x42, 0x01, 0x01, 0x11]));
    final sdpGen1 = server.buildSdp();

    server.resetForReconnect();
    expect(server.cachedSps, isNull);
    final urlGen2 = server.rtspUrl;
    expect(urlGen2.endsWith('/live/2'), isTrue);

    server.pushVideo(
      FrameData(
        rawType: 0,
        frameId: 2,
        frameType: 0,
        frameRate: 15,
        timestamp: 2000,
        codec: VideoCodec.h265,
        payload: makeHevcIdr(widthTag: 0x22),
      ),
    );
    final spsGen2 = server.cachedSps;
    expect(spsGen2, equals([0x42, 0x01, 0x01, 0x22]));
    final sdpGen2 = server.buildSdp();
    expect(sdpGen2, isNot(sdpGen1));
  });
}
