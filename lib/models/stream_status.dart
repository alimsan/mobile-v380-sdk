import 'frame_data.dart';

enum ActiveRoute { none, lan, cloudRelay }

enum StreamPhase {
  idle,
  authenticating,
  connecting,
  buffering,
  streaming,
  authError,
  error,
  reconnecting,
}

class StreamStatus {
  final StreamPhase phase;
  final String message;
  final String? rtspUrl;
  final VideoCodec codec;
  final int width;
  final int height;
  final int fps;
  final int deviceVersion;
  final int authTicket;
  final int sessionId;
  final int keyframeSeq;
  final ActiveRoute activeRoute;
  final String activeRelayIp;

  const StreamStatus({
    this.phase = StreamPhase.idle,
    this.message = '',
    this.rtspUrl,
    this.codec = VideoCodec.unknown,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.deviceVersion = 0,
    this.authTicket = 0,
    this.sessionId = 0,
    this.keyframeSeq = 0,
    this.activeRoute = ActiveRoute.none,
    this.activeRelayIp = '',
  });

  StreamStatus copyWith({
    StreamPhase? phase,
    String? message,
    String? rtspUrl,
    VideoCodec? codec,
    int? width,
    int? height,
    int? fps,
    int? deviceVersion,
    int? authTicket,
    int? sessionId,
    int? keyframeSeq,
    ActiveRoute? activeRoute,
    String? activeRelayIp,
  }) {
    return StreamStatus(
      phase: phase ?? this.phase,
      message: message ?? this.message,
      rtspUrl: rtspUrl ?? this.rtspUrl,
      codec: codec ?? this.codec,
      width: width ?? this.width,
      height: height ?? this.height,
      fps: fps ?? this.fps,
      deviceVersion: deviceVersion ?? this.deviceVersion,
      authTicket: authTicket ?? this.authTicket,
      sessionId: sessionId ?? this.sessionId,
      keyframeSeq: keyframeSeq ?? this.keyframeSeq,
      activeRoute: activeRoute ?? this.activeRoute,
      activeRelayIp: activeRelayIp ?? this.activeRelayIp,
    );
  }
}
