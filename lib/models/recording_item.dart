import '../models/frame_data.dart';
import '../models/stream_status.dart';

enum RecordingType { continuous, alarm, other }

class RecordingItem {
  final int fileId;
  final RecordingType recordType;
  final DateTime startTime;
  final DateTime endTime;

  const RecordingItem({
    required this.fileId,
    required this.recordType,
    required this.startTime,
    required this.endTime,
  });

  Duration get duration {
    final diff = endTime.difference(startTime);
    return diff.isNegative ? Duration.zero : diff;
  }

  bool get isAlarm => recordType == RecordingType.alarm;

  String get timeRangeLabel => '${_fmtHms(startTime)} - ${_fmtHms(endTime)}';

  String get durationLabel {
    final totalSecs = duration.inSeconds;
    final m = totalSecs ~/ 60;
    final s = totalSecs % 60;
    if (m >= 60) {
      final h = m ~/ 60;
      final remM = m % 60;
      return '${h}j ${remM}m';
    }
    if (m > 0) return s > 0 ? '${m}m ${s}d' : '${m}m';
    return '${s}d';
  }

  static String _fmtHms(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RecordingItem &&
        other.fileId == fileId &&
        other.startTime == startTime &&
        other.endTime == endTime;
  }

  @override
  int get hashCode => Object.hash(fileId, startTime, endTime);
}

class SdCardInfo {
  final bool hasSdCard;
  final int totalMb;
  final int freeMb;
  final bool autoRecord;
  final bool alarmRecord;
  final bool audioRecord;
  final String firmwareVersion;
  final String cameraClock;

  const SdCardInfo({
    required this.hasSdCard,
    required this.totalMb,
    required this.freeMb,
    this.autoRecord = false,
    this.alarmRecord = false,
    this.audioRecord = false,
    this.firmwareVersion = '',
    this.cameraClock = '',
  });

  int get usedMb => (totalMb - freeMb).clamp(0, totalMb);

  double get usedFraction {
    if (totalMb <= 0) return 0.0;
    return (usedMb / totalMb).clamp(0.0, 1.0);
  }

  String get totalGbLabel => _formatMb(totalMb);
  String get freeGbLabel => _formatMb(freeMb);
  String get usedGbLabel => _formatMb(usedMb);

  static String _formatMb(int mb) {
    if (mb <= 0) return '0 MB';
    if (mb >= 1024) {
      return '${(mb / 1024.0).toStringAsFixed(2)} GB';
    }
    return '$mb MB';
  }
}

enum PlaybackPhase {
  idle,
  authenticating,
  opening,
  buffering,
  playing,
  paused,
  completed,
  error,
  authError,
}

class PlaybackStatus {
  final PlaybackPhase phase;
  final String message;
  final String? rtspUrl;
  final VideoCodec codec;
  final int width;
  final int height;
  final int currentTimestampMs;
  final ActiveRoute activeRoute;
  final String activeRelayIp;
  final bool isPaused;
  final double speed;
  final int keyframeSeq;

  const PlaybackStatus({
    this.phase = PlaybackPhase.idle,
    this.message = '',
    this.rtspUrl,
    this.codec = VideoCodec.unknown,
    this.width = 0,
    this.height = 0,
    this.currentTimestampMs = 0,
    this.activeRoute = ActiveRoute.none,
    this.activeRelayIp = '',
    this.isPaused = false,
    this.speed = 1.0,
    this.keyframeSeq = 0,
  });

  PlaybackStatus copyWith({
    PlaybackPhase? phase,
    String? message,
    String? rtspUrl,
    VideoCodec? codec,
    int? width,
    int? height,
    int? currentTimestampMs,
    ActiveRoute? activeRoute,
    String? activeRelayIp,
    bool? isPaused,
    double? speed,
    int? keyframeSeq,
  }) {
    return PlaybackStatus(
      phase: phase ?? this.phase,
      message: message ?? this.message,
      rtspUrl: rtspUrl ?? this.rtspUrl,
      codec: codec ?? this.codec,
      width: width ?? this.width,
      height: height ?? this.height,
      currentTimestampMs: currentTimestampMs ?? this.currentTimestampMs,
      activeRoute: activeRoute ?? this.activeRoute,
      activeRelayIp: activeRelayIp ?? this.activeRelayIp,
      isPaused: isPaused ?? this.isPaused,
      speed: speed ?? this.speed,
      keyframeSeq: keyframeSeq ?? this.keyframeSeq,
    );
  }
}
