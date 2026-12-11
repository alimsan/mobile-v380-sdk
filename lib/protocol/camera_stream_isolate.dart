import '../models/camera_config.dart';
import '../models/stream_status.dart';
import 'v380_commands.dart';

abstract class CameraStreamIsolate {
  Stream<StreamStatus> get statusStream;
  Future<void> start(CameraConfig config);
  void sendControl(V380ControlCommand command);
  void setQuality(bool hd);
  void triggerReconnect();
  void gateForFreshKeyframe();
  Future<void> stop();
  Future<void> dispose();
}
