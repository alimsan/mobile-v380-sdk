class DiscoveredDevice {
  final String ip;
  final String mac;
  final int deviceId;
  final int port;

  const DiscoveredDevice({
    required this.ip,
    required this.mac,
    required this.deviceId,
    this.port = 8800,
  });
}
