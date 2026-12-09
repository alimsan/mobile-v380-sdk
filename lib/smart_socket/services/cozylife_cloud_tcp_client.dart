import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'cozylife_client.dart';
import 'cozylife_protocol.dart';

/// Pesan terstruktur dari broker TCP Relay CozyLife (`50.116.19.128:8897/8898`).
class CloudRelayMessage {
  const CloudRelayMessage({
    required this.cmd,
    this.topic,
    this.deviceId,
    this.res,
    this.numSubscribers,
    this.frame,
  });

  final String cmd;
  final String? topic;
  final String? deviceId;
  final int? res;
  final int? numSubscribers;
  final CozyLifeFrame? frame;
}

/// Pembangun & parser frame protokol TCP Relay CozyLife (`cmd=auth/subscribe/publish`).
class CozyLifeCloudRelayProtocol {
  CozyLifeCloudRelayProtocol._();

  static String buildAuthLine(String token) {
    return 'cmd=auth&token=${token.trim()}\r\n';
  }

  static String buildSubscribeLine({
    required String deviceId,
    required String deviceKey,
  }) {
    return 'cmd=subscribe&topic=device_${deviceId.trim()}'
        '&from=control&device_id=${deviceId.trim()}'
        '&device_key=${deviceKey.trim()}\r\n';
  }

  static String buildPublishLine({
    required String deviceId,
    required String deviceKey,
    required String jsonMessage,
  }) {
    final cleanJson = jsonMessage.trimRight();
    return 'cmd=publish&device_id=${deviceId.trim()}'
        '&topic=control_${deviceId.trim()}'
        '&device_key=${deviceKey.trim()}'
        '&message=$cleanJson\r\n';
  }

  static CloudRelayMessage? parseRelayLine(String rawLine) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) return null;

    String headerPart = trimmed;
    String? messagePayload;

    const marker = '&message=';
    final msgIdx = trimmed.indexOf(marker);
    if (msgIdx >= 0) {
      headerPart = trimmed.substring(0, msgIdx);
      messagePayload = trimmed.substring(msgIdx + marker.length);
    }

    final fields = <String, String>{};
    for (final segment in headerPart.split('&')) {
      final eq = segment.indexOf('=');
      if (eq <= 0) continue;
      final k = segment.substring(0, eq).trim();
      final v = segment.substring(eq + 1).trim();
      fields[k] = v;
    }

    final cmd = fields['cmd'];
    if (cmd == null || cmd.isEmpty) return null;

    CozyLifeFrame? frame;
    if (messagePayload != null && messagePayload.isNotEmpty) {
      frame = CozyLifeProtocol.parseFrame(messagePayload);
    }

    return CloudRelayMessage(
      cmd: cmd,
      topic: fields['topic'],
      deviceId: fields['device_id'],
      res: fields['res'] != null ? int.tryParse(fields['res']!) : null,
      numSubscribers: fields['num'] != null ? int.tryParse(fields['num']!) : null,
      frame: frame,
    );
  }
}

/// Target perangkat untuk batch query di 1 koneksi TCP Relay bersama.
class CloudRelayDeviceTarget {
  const CloudRelayDeviceTarget({
    required this.deviceId,
    required this.deviceKey,
    this.includeMetering = true,
  });

  final String deviceId;
  final String deviceKey;
  final bool includeMetering;
}

/// Kontrak client TCP Relay Cloud agar controller mudah diuji dengan mock.
abstract class CozyLifeCloudTcpClientBase {
  Future<CozyLifeSocketState> queryDeviceState({
    required String host,
    required int port,
    required String deviceId,
    required String deviceKey,
    String? token,
    bool includeMetering = true,
    Duration? timeout,
  });

  Future<Map<String, CozyLifeSocketState>> queryDevicesOnRelay({
    required String host,
    required int port,
    required List<CloudRelayDeviceTarget> targets,
    String? token,
    Duration? timeout,
  });

  Future<CozyLifeSocketState> setDeviceSwitch({
    required String host,
    required int port,
    required String deviceId,
    required String deviceKey,
    required bool turnOn,
    String? token,
    bool includeMetering = true,
    Duration? timeout,
  });
}

/// Client TCP Relay Cloud (`50.116.19.128:8897/8898`) untuk kontrol ON/OFF & telemetry via 4G/selular.
class CozyLifeCloudTcpClient implements CozyLifeCloudTcpClientBase {
  CozyLifeCloudTcpClient({
    this.connectTimeout = const Duration(seconds: 4),
    this.responseTimeout = const Duration(seconds: 5),
  });

  final Duration connectTimeout;
  final Duration responseTimeout;

  @override
  Future<CozyLifeSocketState> queryDeviceState({
    required String host,
    required int port,
    required String deviceId,
    required String deviceKey,
    String? token,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    final opTimeout = timeout ?? responseTimeout;
    return _withRelaySession(
      host: host,
      port: port,
      deviceId: deviceId,
      deviceKey: deviceKey,
      token: token,
      timeout: opTimeout,
      action: (session) => _sendQuery(
        session,
        deviceId: deviceId,
        deviceKey: deviceKey,
        includeMetering: includeMetering,
        timeout: opTimeout,
      ),
    );
  }

  @override
  Future<Map<String, CozyLifeSocketState>> queryDevicesOnRelay({
    required String host,
    required int port,
    required List<CloudRelayDeviceTarget> targets,
    String? token,
    Duration? timeout,
  }) async {
    if (targets.isEmpty) return const <String, CozyLifeSocketState>{};

    final opTimeout = timeout ?? responseTimeout;
    Socket? socket;
    _RelayTcpSession? session;

    try {
      socket = await Socket.connect(host, port, timeout: connectTimeout);
      socket.setOption(SocketOption.tcpNoDelay, true);
      session = _RelayTcpSession(socket);

      final expectedSnByDid = <String, String>{};
      final buf = StringBuffer();
      if (token != null && token.trim().isNotEmpty) {
        buf.write(CozyLifeCloudRelayProtocol.buildAuthLine(token));
      }

      for (final target in targets) {
        final sn = CozyLifeProtocol.generateSn();
        expectedSnByDid[target.deviceId] = sn;
        buf.write(
          CozyLifeCloudRelayProtocol.buildSubscribeLine(
            deviceId: target.deviceId,
            deviceKey: target.deviceKey,
          ),
        );
        buf.write(
          CozyLifeCloudRelayProtocol.buildPublishLine(
            deviceId: target.deviceId,
            deviceKey: target.deviceKey,
            jsonMessage: CozyLifeProtocol.buildQueryFrame(
              sn,
              attr: target.includeMetering
                  ? CozyLifeProtocol.meteringAttrs
                  : CozyLifeProtocol.defaultQueryAttrs,
            ),
          ),
        );
      }

      return await session.sendBatchAndWait(
        buf.toString(),
        expectedSnByDid: expectedSnByDid,
        timeout: opTimeout,
      );
    } on SocketException catch (e) {
      throw CozyLifeClientException(
        'Gagal terhubung ke Cloud Relay $host:$port (${e.message}).',
      );
    } on TimeoutException {
      throw CozyLifeClientException(
        'Koneksi ke Cloud Relay $host:$port timeout.',
      );
    } finally {
      await session?.dispose();
      socket?.destroy();
    }
  }

  @override
  Future<CozyLifeSocketState> setDeviceSwitch({
    required String host,
    required int port,
    required String deviceId,
    required String deviceKey,
    required bool turnOn,
    String? token,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    final opTimeout = timeout ?? responseTimeout;
    return _withRelaySession(
      host: host,
      port: port,
      deviceId: deviceId,
      deviceKey: deviceKey,
      token: token,
      timeout: opTimeout,
      action: (session) async {
        final sn = CozyLifeProtocol.generateSn();
        final setLine = CozyLifeCloudRelayProtocol.buildPublishLine(
          deviceId: deviceId,
          deviceKey: deviceKey,
          jsonMessage: CozyLifeProtocol.buildSetSwitchFrame(sn, turnOn),
        );
        final frame = await session.publishAndWait(
          setLine,
          deviceId: deviceId,
          expectedSn: sn,
          timeout: opTimeout,
        );
        if (frame.res != 0) {
          throw CozyLifeClientException(
            'Perintah Cloud ditolak perangkat (res=${frame.res}).',
          );
        }

        try {
          return await _sendQuery(
            session,
            deviceId: deviceId,
            deviceKey: deviceKey,
            includeMetering: includeMetering,
            timeout: opTimeout,
          );
        } catch (_) {
          return frame.toSocketState() ?? CozyLifeSocketState(isOn: turnOn);
        }
      },
    );
  }

  Future<CozyLifeSocketState> _sendQuery(
    _RelayTcpSession session, {
    required String deviceId,
    required String deviceKey,
    required bool includeMetering,
    required Duration timeout,
  }) async {
    if (includeMetering) {
      final sn = CozyLifeProtocol.generateSn();
      final line = CozyLifeCloudRelayProtocol.buildPublishLine(
        deviceId: deviceId,
        deviceKey: deviceKey,
        jsonMessage: CozyLifeProtocol.buildQueryFrame(
          sn,
          attr: CozyLifeProtocol.meteringAttrs,
        ),
      );
      final frame = await session.publishAndWait(
        line,
        deviceId: deviceId,
        expectedSn: sn,
        timeout: timeout,
      );
      if (frame.isSuccess) {
        final state = frame.toSocketState();
        if (state != null) return state;
      }
    }

    final fallbackSn = CozyLifeProtocol.generateSn();
    final fallbackLine = CozyLifeCloudRelayProtocol.buildPublishLine(
      deviceId: deviceId,
      deviceKey: deviceKey,
      jsonMessage: CozyLifeProtocol.buildQueryFrame(
        fallbackSn,
        attr: CozyLifeProtocol.defaultQueryAttrs,
      ),
    );
    final fallbackFrame = await session.publishAndWait(
      fallbackLine,
      deviceId: deviceId,
      expectedSn: fallbackSn,
      timeout: timeout,
    );
    if (!fallbackFrame.isSuccess) {
      throw CozyLifeClientException(
        'Query status Cloud gagal (res=${fallbackFrame.res}).',
      );
    }
    final state = fallbackFrame.toSocketState();
    if (state == null) {
      throw const CozyLifeClientException(
        'Data status soket Cloud tidak ditemukan.',
      );
    }
    return state;
  }

  Future<T> _withRelaySession<T>({
    required String host,
    required int port,
    required String deviceId,
    required String deviceKey,
    String? token,
    required Duration timeout,
    required Future<T> Function(_RelayTcpSession session) action,
  }) async {
    Socket? socket;
    _RelayTcpSession? session;
    try {
      socket = await Socket.connect(host, port, timeout: connectTimeout);
      socket.setOption(SocketOption.tcpNoDelay, true);
      session = _RelayTcpSession(socket);

      final initBuffer = StringBuffer();
      if (token != null && token.trim().isNotEmpty) {
        initBuffer.write(CozyLifeCloudRelayProtocol.buildAuthLine(token));
      }
      initBuffer.write(
        CozyLifeCloudRelayProtocol.buildSubscribeLine(
          deviceId: deviceId,
          deviceKey: deviceKey,
        ),
      );
      session.sendRaw(initBuffer.toString());

      return await action(session);
    } on SocketException catch (e) {
      throw CozyLifeClientException(
        'Gagal terhubung ke Cloud Relay $host:$port (${e.message}).',
      );
    } on TimeoutException {
      throw CozyLifeClientException(
        'Koneksi ke Cloud Relay $host:$port timeout.',
      );
    } finally {
      await session?.dispose();
      socket?.destroy();
    }
  }
}

class _RelayTcpSession {
  _RelayTcpSession(this._socket) {
    _subscription = _socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      _onLine,
      onError: (Object err) {
        _streamError = err;
        if (_pendingCompleter != null && !_pendingCompleter!.isCompleted) {
          _pendingCompleter!.completeError(
            CozyLifeClientException('Koneksi Cloud Relay terputus: $err'),
          );
        }
        if (_batchCompleter != null && !_batchCompleter!.isCompleted) {
          _batchCompleter!.complete(
            Map<String, CozyLifeSocketState>.from(_batchResults ?? const {}),
          );
        }
      },
      onDone: () {
        _isClosed = true;
        if (_pendingCompleter != null && !_pendingCompleter!.isCompleted) {
          _pendingCompleter!.completeError(
            const CozyLifeClientException('Cloud Relay menutup koneksi.'),
          );
        }
        if (_batchCompleter != null && !_batchCompleter!.isCompleted) {
          _batchCompleter!.complete(
            Map<String, CozyLifeSocketState>.from(_batchResults ?? const {}),
          );
        }
      },
      cancelOnError: true,
    );
  }

  final Socket _socket;
  late final StreamSubscription<String> _subscription;
  final Queue<CloudRelayMessage> _buffered = Queue<CloudRelayMessage>();

  Completer<CozyLifeFrame>? _pendingCompleter;
  String? _expectedDeviceId;
  String? _expectedSn;
  Completer<Map<String, CozyLifeSocketState>>? _batchCompleter;
  Map<String, String>? _batchExpectedSn;
  Set<String>? _batchRemainingDids;
  Map<String, CozyLifeSocketState>? _batchResults;
  Object? _streamError;
  bool _isClosed = false;

  void sendRaw(String text) {
    _socket.add(utf8.encode(text));
  }

  Future<Map<String, CozyLifeSocketState>> sendBatchAndWait(
    String payload, {
    required Map<String, String> expectedSnByDid,
    required Duration timeout,
  }) async {
    if (_streamError != null) {
      throw CozyLifeClientException('Cloud Relay error: $_streamError');
    }
    if (_isClosed) {
      throw const CozyLifeClientException('Koneksi Cloud Relay sudah tertutup.');
    }

    final completer = Completer<Map<String, CozyLifeSocketState>>();
    final results = <String, CozyLifeSocketState>{};
    final remaining = expectedSnByDid.keys.toSet();

    _batchCompleter = completer;
    _batchExpectedSn = expectedSnByDid;
    _batchRemainingDids = remaining;
    _batchResults = results;

    _socket.add(utf8.encode(payload));
    await _socket.flush().timeout(timeout);

    try {
      return await completer.future.timeout(
        timeout,
        onTimeout: () => Map<String, CozyLifeSocketState>.from(results),
      );
    } finally {
      _batchCompleter = null;
      _batchExpectedSn = null;
      _batchRemainingDids = null;
      _batchResults = null;
    }
  }

  Future<CozyLifeFrame> publishAndWait(
    String relayLine, {
    required String deviceId,
    required String expectedSn,
    required Duration timeout,
  }) async {
    if (_streamError != null) {
      throw CozyLifeClientException('Cloud Relay error: $_streamError');
    }
    if (_isClosed) {
      throw const CozyLifeClientException('Koneksi Cloud Relay sudah tertutup.');
    }

    final completer = Completer<CozyLifeFrame>();
    _expectedDeviceId = deviceId;
    _expectedSn = expectedSn;
    _pendingCompleter = completer;

    // Proses pesan yang mungkin sudah tiba di buffer terlebih dahulu.
    while (_buffered.isNotEmpty) {
      final msg = _buffered.removeFirst();
      _handleMessage(msg);
      if (completer.isCompleted) {
        return completer.future;
      }
    }

    _socket.add(utf8.encode(relayLine));
    await _socket.flush().timeout(timeout);

    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      throw const CozyLifeClientException(
        'Timeout menunggu balasan perangkat via Cloud Relay.',
      );
    } finally {
      _pendingCompleter = null;
      _expectedDeviceId = null;
      _expectedSn = null;
    }
  }

  void _onLine(String line) {
    final msg = CozyLifeCloudRelayProtocol.parseRelayLine(line);
    if (msg == null) return;

    if (_batchCompleter != null && !_batchCompleter!.isCompleted) {
      _handleBatchMessage(msg);
      return;
    }

    if (_pendingCompleter == null || _pendingCompleter!.isCompleted) {
      _buffered.addLast(msg);
      return;
    }
    _handleMessage(msg);
  }

  void _handleBatchMessage(CloudRelayMessage msg) {
    final completer = _batchCompleter;
    final expectedSn = _batchExpectedSn;
    final remaining = _batchRemainingDids;
    final results = _batchResults;
    if (completer == null ||
        completer.isCompleted ||
        expectedSn == null ||
        remaining == null ||
        results == null) {
      return;
    }

    if (msg.cmd == 'publish' &&
        msg.topic != null &&
        msg.topic!.startsWith('control_')) {
      final did = msg.topic!.substring('control_'.length);
      if ((msg.res != null && msg.res != 1) || msg.numSubscribers == 0) {
        remaining.remove(did);
      }
    } else if (msg.cmd == 'publish' &&
        msg.topic != null &&
        msg.topic!.startsWith('device_') &&
        msg.frame != null) {
      final did = msg.topic!.substring('device_'.length);
      final targetSn = expectedSn[did];
      if (targetSn != null && msg.frame!.sn == targetSn) {
        final state = msg.frame!.toSocketState();
        if (state != null) {
          results[did] = state;
        }
        remaining.remove(did);
      }
    }

    if (remaining.isEmpty && !completer.isCompleted) {
      completer.complete(Map<String, CozyLifeSocketState>.from(results));
    }
  }

  void _handleMessage(CloudRelayMessage msg) {
    final completer = _pendingCompleter;
    final did = _expectedDeviceId;
    final sn = _expectedSn;
    if (completer == null || completer.isCompleted || did == null || sn == null) {
      return;
    }

    // Broker ack: `cmd=publish&topic=control_<did>&res=1&num=1`
    if (msg.cmd == 'publish' && msg.topic == 'control_$did') {
      if (msg.res != null && msg.res != 1) {
        completer.completeError(
          CozyLifeClientException(
            'Cloud Relay menolak perintah (res=${msg.res}).',
          ),
        );
        return;
      }
      if (msg.numSubscribers == 0) {
        completer.completeError(
          const CozyLifeClientException(
            'Perangkat sedang offline di CozyLife Cloud Relay.',
          ),
        );
        return;
      }
    }

    // Device response: `cmd=publish&device_id=<did>&topic=device_<did>&message={...}`
    if (msg.cmd == 'publish' &&
        msg.topic == 'device_$did' &&
        msg.frame != null &&
        msg.frame!.sn == sn) {
      completer.complete(msg.frame!);
    }
  }

  Future<void> dispose() async {
    await _subscription.cancel();
  }
}
