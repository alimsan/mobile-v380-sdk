import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'cozylife_protocol.dart';

class CozyLifeProbeResult {
  const CozyLifeProbeResult({
    required this.ip,
    required this.port,
    required this.info,
    this.state,
  });

  final String ip;
  final int port;
  final CozyLifeDeviceInfo info;
  final CozyLifeSocketState? state;
}

class CozyLifeClientException implements Exception {
  const CozyLifeClientException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Kontrak client CozyLife agar controller mudah diuji dengan mock.
abstract class CozyLifeClientBase {
  Future<CozyLifeDeviceInfo> fetchInfo(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  });

  Future<CozyLifeSocketState> queryState(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  });

  Future<CozyLifeSocketState> setSwitch(
    String ip,
    bool turnOn, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  });

  Future<CozyLifeProbeResult?> probeDevice(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  });
}

/// Client TCP lokal untuk perangkat CozyLife (port 5555).
/// Menggunakan koneksi singkat per transaksi agar chip LN-02 tidak kehabisan slot
/// dan aplikasi CozyLife resmi tetap bisa berjalan bersamaan.
class CozyLifeTcpClient implements CozyLifeClientBase {
  CozyLifeTcpClient({
    this.connectTimeout = const Duration(seconds: 2),
    this.responseTimeout = const Duration(milliseconds: 2500),
  });

  final Duration connectTimeout;
  final Duration responseTimeout;

  @override
  Future<CozyLifeDeviceInfo> fetchInfo(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    return _withConnection(ip, port, timeout ?? connectTimeout, (session) async {
      return _sendInfo(session, timeout ?? responseTimeout);
    });
  }

  @override
  Future<CozyLifeSocketState> queryState(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    final opTimeout = timeout ?? responseTimeout;
    return _withConnection(ip, port, timeout ?? connectTimeout, (session) async {
      return _sendQuery(
        session,
        includeMetering: includeMetering,
        timeout: opTimeout,
      );
    });
  }

  @override
  Future<CozyLifeSocketState> setSwitch(
    String ip,
    bool turnOn, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    final opTimeout = timeout ?? responseTimeout;
    return _withConnection(ip, port, timeout ?? connectTimeout, (session) async {
      final sn = CozyLifeProtocol.generateSn();
      final frame = await session.sendAndWait(
        CozyLifeProtocol.buildSetSwitchFrame(sn, turnOn),
        expectedSn: sn,
        timeout: opTimeout,
      );
      if (frame.res != 0) {
        throw CozyLifeClientException(
          'Perintah ditolak perangkat (res=${frame.res}).',
        );
      }

      // Query ulang untuk memastikan status relay & daya terbaru.
      try {
        return await _sendQuery(
          session,
          includeMetering: includeMetering,
          timeout: opTimeout,
        );
      } catch (_) {
        return frame.toSocketState() ?? CozyLifeSocketState(isOn: turnOn);
      }
    });
  }

  @override
  Future<CozyLifeProbeResult?> probeDevice(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    final opTimeout = timeout ?? const Duration(milliseconds: 600);
    try {
      return await _withConnection(ip, port, opTimeout, (session) async {
        final info = await _sendInfo(session, opTimeout);
        CozyLifeSocketState? state;
        try {
          state = await _sendQuery(
            session,
            includeMetering: true,
            timeout: opTimeout,
          );
        } catch (_) {
          state = null;
        }
        return CozyLifeProbeResult(
          ip: ip,
          port: port,
          info: info,
          state: state,
        );
      });
    } catch (_) {
      return null;
    }
  }

  Future<CozyLifeDeviceInfo> _sendInfo(
    _TcpSession session,
    Duration timeout,
  ) async {
    final sn = CozyLifeProtocol.generateSn();
    final frame = await session.sendAndWait(
      CozyLifeProtocol.buildInfoFrame(sn),
      expectedSn: sn,
      timeout: timeout,
    );
    if (!frame.isSuccess) {
      throw CozyLifeClientException(
        'Gagal membaca info perangkat (res=${frame.res}).',
      );
    }
    final info = frame.toDeviceInfo();
    if (info == null) {
      throw const CozyLifeClientException('Format info perangkat tidak valid.');
    }
    return info;
  }

  Future<CozyLifeSocketState> _sendQuery(
    _TcpSession session, {
    required bool includeMetering,
    required Duration timeout,
  }) async {
    if (includeMetering) {
      final sn = CozyLifeProtocol.generateSn();
      final frame = await session.sendAndWait(
        CozyLifeProtocol.buildQueryFrame(
          sn,
          attr: CozyLifeProtocol.meteringAttrs,
        ),
        expectedSn: sn,
        timeout: timeout,
      );
      if (frame.isSuccess) {
        final state = frame.toSocketState();
        if (state != null) return state;
      }
    }

    final fallbackSn = CozyLifeProtocol.generateSn();
    final fallbackFrame = await session.sendAndWait(
      CozyLifeProtocol.buildQueryFrame(
        fallbackSn,
        attr: CozyLifeProtocol.defaultQueryAttrs,
      ),
      expectedSn: fallbackSn,
      timeout: timeout,
    );
    if (!fallbackFrame.isSuccess) {
      throw CozyLifeClientException(
        'Query status gagal (res=${fallbackFrame.res}).',
      );
    }
    final state = fallbackFrame.toSocketState();
    if (state == null) {
      throw const CozyLifeClientException('Data status soket tidak ditemukan.');
    }
    return state;
  }

  Future<T> _withConnection<T>(
    String ip,
    int port,
    Duration connTimeout,
    Future<T> Function(_TcpSession session) action,
  ) async {
    Socket? socket;
    _TcpSession? session;
    try {
      socket = await Socket.connect(ip, port, timeout: connTimeout);
      socket.setOption(SocketOption.tcpNoDelay, true);
      session = _TcpSession(socket);
      return await action(session);
    } on SocketException catch (e) {
      throw CozyLifeClientException('Tidak dapat terhubung ke $ip:$port (${e.message}).');
    } on TimeoutException {
      throw CozyLifeClientException('Koneksi ke $ip:$port timeout.');
    } finally {
      await session?.dispose();
      socket?.destroy();
    }
  }
}

class _TcpSession {
  _TcpSession(this._socket) {
    _subscription = _socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (line) {
        final frame = CozyLifeProtocol.parseFrame(line);
        if (frame == null) return;
        if (_pendingCompleter != null &&
            !_pendingCompleter!.isCompleted &&
            frame.sn == _expectedSn) {
          _pendingCompleter!.complete(frame);
        } else {
          _bufferedFrames.addLast(frame);
        }
      },
      onError: (Object err) {
        _streamError = err;
        if (_pendingCompleter != null && !_pendingCompleter!.isCompleted) {
          _pendingCompleter!.completeError(
            CozyLifeClientException('Koneksi terputus: $err'),
          );
        }
      },
      onDone: () {
        _isClosed = true;
        if (_pendingCompleter != null && !_pendingCompleter!.isCompleted) {
          _pendingCompleter!.completeError(
            const CozyLifeClientException('Perangkat menutup koneksi.'),
          );
        }
      },
      cancelOnError: true,
    );
  }

  final Socket _socket;
  late final StreamSubscription<String> _subscription;
  final Queue<CozyLifeFrame> _bufferedFrames = Queue<CozyLifeFrame>();

  Completer<CozyLifeFrame>? _pendingCompleter;
  String? _expectedSn;
  Object? _streamError;
  bool _isClosed = false;

  Future<CozyLifeFrame> sendAndWait(
    String payload, {
    required String expectedSn,
    required Duration timeout,
  }) async {
    if (_streamError != null) {
      throw CozyLifeClientException('Koneksi error: $_streamError');
    }
    if (_isClosed) {
      throw const CozyLifeClientException('Koneksi sudah tertutup.');
    }

    final completer = Completer<CozyLifeFrame>();
    _expectedSn = expectedSn;
    _pendingCompleter = completer;

    // Cek apabila frame yang cocok sudah datang lebih dulu di buffer.
    for (final frame in _bufferedFrames) {
      if (frame.sn == expectedSn) {
        _bufferedFrames.remove(frame);
        _pendingCompleter = null;
        _expectedSn = null;
        return frame;
      }
    }

    _socket.add(utf8.encode(payload));
    await _socket.flush().timeout(timeout);

    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      throw const CozyLifeClientException('Timeout menunggu balasan perangkat.');
    } finally {
      _pendingCompleter = null;
      _expectedSn = null;
    }
  }

  Future<void> dispose() async {
    await _subscription.cancel();
  }
}
