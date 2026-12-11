import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../models/camera_config.dart';
import '../models/frame_data.dart';
import '../models/stream_status.dart';
import '../protocol/v380_commands.dart';
import 'icam365_models.dart';
import 'tange_sctp_engine.dart';
import 'tange_signaling_client.dart';
import 'tange_stun_turn.dart';

abstract class _TangeMediaTransport {
  ActiveRoute get route;
  String get relayIp;
  Stream<Uint8List> get packets;
  void send(Uint8List payload);
  void addRemoteCandidate(TangeIceCandidate candidate) {}
  Future<void> close();
}

class _LanUdpMediaTransport implements _TangeMediaTransport {
  final RawDatagramSocket _udp;
  final InternetAddress _peerAddr;
  final int _peerPort;
  final TangeSignalResult _signal;
  final StreamController<Uint8List> _packetCtrl =
      StreamController<Uint8List>.broadcast();
  final Completer<void> _iceConnected = Completer<void>();

  StreamSubscription<RawSocketEvent>? _sub;
  Timer? _keepaliveTimer;
  bool _closed = false;

  _LanUdpMediaTransport._(
    this._udp,
    this._peerAddr,
    this._peerPort,
    this._signal,
  );

  @override
  ActiveRoute get route => ActiveRoute.lan;

  @override
  String get relayIp => _peerAddr.address;

  @override
  Stream<Uint8List> get packets => _packetCtrl.stream;

  static Future<String> _resolveLocalIpFor(String peerIp) async {
    try {
      final parts = peerIp.split('.');
      final prefix = parts.length == 4 ? '${parts[0]}.${parts[1]}.${parts[2]}.' : '';
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          fallback ??= addr.address;
          if (prefix.isNotEmpty && addr.address.startsWith(prefix)) {
            return addr.address;
          }
        }
      }
      if (fallback != null && fallback.isNotEmpty) return fallback;
    } catch (_) {}
    return '192.168.1.10';
  }

  static Future<_LanUdpMediaTransport?> connect({
    required TangeSignalingClient signaling,
    required TangeSignalResult signal,
    required TangeIceCandidate hostCandidate,
    Duration timeout = const Duration(milliseconds: 1800),
  }) async {
    final peerAddr = InternetAddress.tryParse(hostCandidate.ip);
    if (peerAddr == null) return null;

    final udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final localIp = await _resolveLocalIpFor(hostCandidate.ip);
    signaling.sendCandidate(type: 'host', ip: localIp, port: udp.port);

    final transport = _LanUdpMediaTransport._(
      udp,
      peerAddr,
      hostCandidate.port,
      signal,
    );
    transport._startListening();

    final probeTimer = Timer.periodic(const Duration(milliseconds: 240), (_) {
      transport._sendBindingProbe();
    });
    transport._sendBindingProbe();

    try {
      await transport._iceConnected.future.timeout(timeout);
      probeTimer.cancel();
      transport._startKeepalive();
      return transport;
    } catch (_) {
      probeTimer.cancel();
      await transport.close();
      return null;
    }
  }

  void _startListening() {
    _sub = _udp.listen((event) {
      if (_closed || event != RawSocketEvent.read) return;
      Datagram? dg;
      while ((dg = _udp.receive()) != null) {
        final data = dg!.data;
        if (TangeStunTurn.isStunPacket(data)) {
          final pkt = TangeStunTurn.parsePacket(data);
          if (pkt == null) continue;
          if (pkt.messageType == TangeStunTurn.bindingRequest) {
            final resp = TangeStunTurn.buildIceBindingResponse(
              requestTransactionId: pkt.transactionId,
              peerIp: dg.address.address,
              peerPort: dg.port,
              localPwd: _signal.localPwd,
            );
            _udp.send(resp, dg.address, dg.port);
            if (!_iceConnected.isCompleted) _iceConnected.complete();
          } else if (pkt.messageType == TangeStunTurn.bindingResponse) {
            if (!_iceConnected.isCompleted) _iceConnected.complete();
          }
        } else if (TangeSctpEngine.isSctpPacket(data)) {
          if (!_iceConnected.isCompleted) _iceConnected.complete();
          if (!_packetCtrl.isClosed) _packetCtrl.add(data);
        }
      }
    });
  }

  void _sendBindingProbe() {
    if (_closed) return;
    final req = TangeStunTurn.buildIceBindingRequest(
      remoteUfrag: _signal.remoteUfrag,
      localUfrag: _signal.localUfrag,
      remotePwd: _signal.remotePwd,
    );
    try {
      _udp.send(req, _peerAddr, _peerPort);
    } catch (_) {}
  }

  void _startKeepalive() {
    _keepaliveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _sendBindingProbe();
    });
  }

  @override
  void addRemoteCandidate(TangeIceCandidate candidate) {}

  @override
  void send(Uint8List payload) {
    if (_closed) return;
    try {
      _udp.send(payload, _peerAddr, _peerPort);
    } catch (_) {}
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _keepaliveTimer?.cancel();
    await _sub?.cancel();
    _udp.close();
    if (!_packetCtrl.isClosed) await _packetCtrl.close();
  }
}

class _TurnTcpMediaTransport implements _TangeMediaTransport {
  static const int _boundChannelNumber = 0x4002;

  final Socket _socket;
  final TangeTurnServer _server;
  final TangeSignalResult _signal;
  final TurnTcpFramingBuffer _framing = TurnTcpFramingBuffer();
  final StreamController<Uint8List> _packetCtrl =
      StreamController<Uint8List>.broadcast();

  final Completer<ParsedStunPacket> _allocate401 = Completer<ParsedStunPacket>();
  final Completer<ParsedStunPacket> _allocateOk = Completer<ParsedStunPacket>();
  final Completer<StunAddress> _icePeerConnected = Completer<StunAddress>();

  StreamSubscription<Uint8List>? _sub;
  Timer? _probeTimer;
  Timer? _refreshTimer;
  String _realm = '';
  String _nonce = '';
  Uint8List _ltKey = Uint8List(0);

  StunAddress? _lockedPeer;
  bool _channelBound = false;
  bool _closed = false;
  final Set<String> _permittedPeers = <String>{};
  final List<StunAddress> _peerTargets = <StunAddress>[];

  _TurnTcpMediaTransport._(this._socket, this._server, this._signal);

  @override
  ActiveRoute get route => ActiveRoute.cloudRelay;

  @override
  String get relayIp => _server.host;

  @override
  Stream<Uint8List> get packets => _packetCtrl.stream;

  static Future<_TurnTcpMediaTransport> connect({
    required TangeSignalingClient signaling,
    required TangeSignalResult signal,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final sorted = List<TangeTurnServer>.from(signal.turnServers)
      ..sort((a, b) {
        if (a.isTcp != b.isTcp) return a.isTcp ? -1 : 1;
        if (a.port == 4478 && b.port != 4478) return -1;
        if (b.port == 4478 && a.port != 4478) return 1;
        return 0;
      });
    final tcpTurns = sorted.where((s) => s.isTcp).toList();
    if (tcpTurns.isEmpty) {
      throw const SocketException('Tidak ada server TURN TCP yang tersedia.');
    }

    Socket? sock;
    TangeTurnServer? chosen;
    Object? lastErr;
    for (final s in tcpTurns) {
      try {
        sock = await Socket.connect(
          s.host,
          s.port,
          timeout: const Duration(seconds: 4),
        );
        sock.setOption(SocketOption.tcpNoDelay, true);
        chosen = s;
        break;
      } catch (e) {
        lastErr = e;
      }
    }
    if (sock == null || chosen == null) {
      throw SocketException('Gagal terhubung ke server TURN: $lastErr');
    }

    final transport = _TurnTcpMediaTransport._(sock, chosen, signal);
    transport._startListening();

    try {
      await transport._allocate(signaling).timeout(timeout);
      for (final cand in signal.remoteCandidates) {
        if (cand.type == 'relay' || cand.type == 'srflx') {
          transport.addRemoteCandidate(cand);
        }
      }
      transport._probeTimer = Timer.periodic(
        const Duration(milliseconds: 300),
        (_) => transport._sendIceProbes(),
      );
      transport._sendIceProbes();

      final locked = await transport._icePeerConnected.future.timeout(timeout);
      transport._probeTimer?.cancel();
      transport._bindChannel(locked);
      transport._startRefreshLoop();
      return transport;
    } catch (e) {
      await transport.close();
      rethrow;
    }
  }

  void _startListening() {
    _sub = _socket.listen(
      (chunk) {
        if (_closed) return;
        try {
          _framing.add(chunk);
          for (final frame in _framing.takeFrames()) {
            _handleTurnFrame(frame);
          }
        } catch (_) {
          close();
        }
      },
      onError: (_) => close(),
      onDone: () => close(),
      cancelOnError: true,
    );
  }

  void _handleTurnFrame(TurnTcpFrame frame) {
    if (frame.isChannelData) {
      if (TangeSctpEngine.isSctpPacket(frame.payload)) {
        if (!_packetCtrl.isClosed) _packetCtrl.add(frame.payload);
      } else if (TangeStunTurn.isStunPacket(frame.payload)) {
        final inner = TangeStunTurn.parsePacket(frame.payload);
        if (inner != null && _lockedPeer != null) {
          _handleInnerStun(inner, _lockedPeer!);
        }
      }
      return;
    }

    final stun = TangeStunTurn.parsePacket(frame.payload);
    if (stun == null) return;

    if (stun.messageType == TangeStunTurn.allocateError) {
      if (!_allocate401.isCompleted) _allocate401.complete(stun);
    } else if (stun.messageType == TangeStunTurn.allocateResponse) {
      if (!_allocateOk.isCompleted) _allocateOk.complete(stun);
    } else if (stun.messageType == TangeStunTurn.channelBindResponse) {
      _channelBound = true;
    } else if (stun.messageType == TangeStunTurn.dataIndication) {
      final rawPeer = stun.attributes[TangeStunTurn.attrXorPeerAddress];
      final rawData = stun.attributes[TangeStunTurn.attrData];
      if (rawPeer == null || rawData == null) return;
      final peer = TangeStunTurn.parseXorAddress(rawPeer);
      if (peer == null) return;

      if (TangeStunTurn.isStunPacket(rawData)) {
        final inner = TangeStunTurn.parsePacket(rawData);
        if (inner != null) {
          _handleInnerStun(inner, peer);
        }
      } else if (TangeSctpEngine.isSctpPacket(rawData)) {
        _lockedPeer ??= peer;
        if (!_icePeerConnected.isCompleted) _icePeerConnected.complete(peer);
        if (!_packetCtrl.isClosed) _packetCtrl.add(rawData);
      }
    }
  }

  void _handleInnerStun(ParsedStunPacket inner, StunAddress peer) {
    if (inner.messageType == TangeStunTurn.bindingRequest) {
      final resp = TangeStunTurn.buildIceBindingResponse(
        requestTransactionId: inner.transactionId,
        peerIp: peer.ip,
        peerPort: peer.port,
        localPwd: _signal.localPwd,
      );
      _sendToPeer(peer, resp);
      _lockedPeer ??= peer;
      if (!_icePeerConnected.isCompleted) _icePeerConnected.complete(peer);
    } else if (inner.messageType == TangeStunTurn.bindingResponse) {
      _lockedPeer ??= peer;
      if (!_icePeerConnected.isCompleted) _icePeerConnected.complete(peer);
    }
  }

  Future<void> _allocate(TangeSignalingClient signaling) async {
    _socket.add(TangeStunTurn.buildAllocateUnauth());
    final err = await _allocate401.future;
    _realm = err.attrString(TangeStunTurn.attrRealm);
    _nonce = err.attrString(TangeStunTurn.attrNonce);
    _ltKey = TangeStunTurn.computeLongTermKey(
      username: _server.username,
      realm: _realm,
      password: _server.password,
    );

    _socket.add(
      TangeStunTurn.buildAllocateAuth(
        username: _server.username,
        realm: _realm,
        nonce: _nonce,
        longTermKey: _ltKey,
      ),
    );
    final ok = await _allocateOk.future;
    final relBytes = ok.attributes[TangeStunTurn.attrXorRelayedAddress];
    final rel = relBytes != null ? TangeStunTurn.parseXorAddress(relBytes) : null;
    if (rel == null) {
      throw const SocketException('TURN Allocate gagal mengembalikan relay address.');
    }

    signaling.sendCandidate(
      type: 'relay',
      ip: rel.ip,
      port: rel.port,
      relatedIp: _socket.address.address,
      relatedPort: _socket.port,
    );
  }

  @override
  void addRemoteCandidate(TangeIceCandidate candidate) {
    if (_closed || _ltKey.isEmpty) return;
    if (candidate.type != 'relay' && candidate.type != 'srflx') return;
    final key = '${candidate.ip}:${candidate.port}';
    if (_permittedPeers.add(key)) {
      _peerTargets.add(StunAddress(candidate.ip, candidate.port));
      try {
        _socket.add(
          TangeStunTurn.buildCreatePermission(
            peerIp: candidate.ip,
            peerPort: candidate.port,
            username: _server.username,
            realm: _realm,
            nonce: _nonce,
            longTermKey: _ltKey,
          ),
        );
      } catch (_) {}
    }
  }

  void _sendIceProbes() {
    if (_closed) return;
    for (final target in List<StunAddress>.from(_peerTargets)) {
      final req = TangeStunTurn.buildIceBindingRequest(
        remoteUfrag: _signal.remoteUfrag,
        localUfrag: _signal.localUfrag,
        remotePwd: _signal.remotePwd,
      );
      _sendToPeer(target, req);
    }
  }

  void _bindChannel(StunAddress peer) {
    if (_closed) return;
    _lockedPeer = peer;
    try {
      _socket.add(
        TangeStunTurn.buildChannelBind(
          channel: _boundChannelNumber,
          peerIp: peer.ip,
          peerPort: peer.port,
          username: _server.username,
          realm: _realm,
          nonce: _nonce,
          longTermKey: _ltKey,
        ),
      );
    } catch (_) {}
  }

  void _startRefreshLoop() {
    _refreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (_closed) return;
      try {
        _socket.add(
          TangeStunTurn.buildRefreshAuth(
            lifetimeSeconds: 600,
            username: _server.username,
            realm: _realm,
            nonce: _nonce,
            longTermKey: _ltKey,
          ),
        );
        final peer = _lockedPeer;
        if (peer != null) {
          _bindChannel(peer);
          final keepalive = TangeStunTurn.buildIceBindingRequest(
            remoteUfrag: _signal.remoteUfrag,
            localUfrag: _signal.localUfrag,
            remotePwd: _signal.remotePwd,
          );
          send(keepalive);
        }
      } catch (_) {}
    });
  }

  void _sendToPeer(StunAddress peer, Uint8List payload) {
    if (_closed) return;
    try {
      _socket.add(
        TangeStunTurn.buildSendIndication(
          peerIp: peer.ip,
          peerPort: peer.port,
          data: payload,
        ),
      );
    } catch (_) {}
  }

  @override
  void send(Uint8List payload) {
    if (_closed) return;
    final peer = _lockedPeer;
    if (peer == null) return;
    try {
      if (_channelBound) {
        _socket.add(
          TangeStunTurn.buildChannelData(_boundChannelNumber, payload),
        );
      } else {
        _sendToPeer(peer, payload);
      }
    } catch (_) {}
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _probeTimer?.cancel();
    _refreshTimer?.cancel();
    await _sub?.cancel();
    try {
      _socket.destroy();
    } catch (_) {}
    if (!_packetCtrl.isClosed) await _packetCtrl.close();
  }
}

class Icam365StreamClient {
  final String deviceUuid;
  final String devicePassword;
  final String cloudSignalConfig;
  bool _targetHdQuality;
  final bool progressiveHdUpgrade;
  final ConnectionMode connectionMode;

  final void Function(FrameData frame)? onVideoFrame;
  final void Function(FrameData frame)? onAudioFrame;
  final void Function(ActiveRoute route, String relayIp)? onTransportReady;
  final void Function(String reason)? onDisconnected;
  final void Function(String message)? onAuthFailed;

  TangeSignalingClient? _signaling;
  _TangeMediaTransport? _transport;
  TangeSctpEngine? _sctp;
  Uint8List? _key16;
  StreamSubscription<Uint8List>? _packetSub;
  Timer? _watchdogTimer;
  Timer? _hdUpgradeTimer;
  Timer? _startMediaRetryTimer;
  DateTime _lastVideoFrameAt = DateTime.now();
  bool _stopped = false;
  bool _startedMedia = false;
  bool _upgradedToHd = false;
  int _videoFrameCount = 0;
  Completer<void>? _authCompleter;

  Icam365StreamClient({
    required this.deviceUuid,
    required this.devicePassword,
    required this.cloudSignalConfig,
    bool hdQuality = true,
    this.progressiveHdUpgrade = false,
    this.connectionMode = ConnectionMode.auto,
    this.onVideoFrame,
    this.onAudioFrame,
    this.onTransportReady,
    this.onDisconnected,
    this.onAuthFailed,
  }) : _targetHdQuality = hdQuality;

  /// Menguji koneksi signaling TCP 9000 tanpa membuka stream media penuh.
  static Future<({bool success, String message})> testSignaling({
    required String deviceUuid,
    required String cloudSignalConfig,
  }) async {
    final parsed = Icam365ParsedSignalConfig.parse(cloudSignalConfig);
    if (parsed == null) {
      return (
        success: false,
        message: 'Signal Config (tgwebrtc2) tidak valid atau kosong.',
      );
    }
    if (deviceUuid.trim().isEmpty) {
      return (success: false, message: 'Device UUID tidak boleh kosong.');
    }

    final signaling = TangeSignalingClient();
    try {
      final res = await signaling.connectAndNegotiate(
        signalConfig: parsed,
        deviceUuid: deviceUuid.trim(),
        timeout: const Duration(seconds: 5),
      );
      await signaling.sendHangupAndClose();
      final cands = res.remoteCandidates.map((c) => c.type).toSet().join(', ');
      return (
        success: true,
        message: 'Signaling OK (ufrag=${res.remoteUfrag}, jalur: $cands)',
      );
    } catch (e) {
      await signaling.close();
      return (success: false, message: 'Gagal terhubung ke signaling: $e');
    }
  }

  Future<bool> connectAndStream() async {
    if (_stopped) return false;
    final parsed = Icam365ParsedSignalConfig.parse(cloudSignalConfig);
    if (parsed == null) {
      onAuthFailed?.call('Konfigurasi tgwebrtc2 kamera iCam365 tidak valid.');
      return false;
    }
    if (deviceUuid.trim().isEmpty) {
      onAuthFailed?.call('Device UUID kamera iCam365 kosong.');
      return false;
    }

    final signaling = TangeSignalingClient();
    _signaling = signaling;

    try {
      final signal = await signaling.connectAndNegotiate(
        signalConfig: parsed,
        deviceUuid: deviceUuid,
        onCandidate: (cand) => _transport?.addRemoteCandidate(cand),
      );
      if (_stopped) return false;
      _key16 = signal.key16;

      _TangeMediaTransport? transport;

      if (connectionMode != ConnectionMode.cloudRelay) {
        final hostCand = signal.remoteCandidates.cast<TangeIceCandidate?>().firstWhere(
              (c) => c?.type == 'host',
              orElse: () => null,
            );
        if (hostCand != null) {
          transport = await _LanUdpMediaTransport.connect(
            signaling: signaling,
            signal: signal,
            hostCandidate: hostCand,
          );
        }
        if (transport == null && connectionMode == ConnectionMode.lanOnly) {
          onDisconnected?.call('Koneksi LAN Direct UDP iCam365 gagal / timeout.');
          return false;
        }
      }

      if (transport == null && connectionMode != ConnectionMode.lanOnly) {
        transport = await _TurnTcpMediaTransport.connect(
          signaling: signaling,
          signal: signal,
        );
      }

      if (transport == null || _stopped) {
        onDisconnected?.call('Tidak ada transport media iCam365 yang berhasil.');
        return false;
      }

      _transport = transport;
      onTransportReady?.call(transport.route, transport.relayIp);

      final sctp = TangeSctpEngine();
      _sctp = sctp;
      _authCompleter = Completer<void>();

      _packetSub = transport.packets.listen(
        _handleSctpPacket,
        onDone: () {
          if (!_stopped) {
            onDisconnected?.call('Koneksi media iCam365 terputus.');
          }
        },
        onError: (_) {
          if (!_stopped) {
            onDisconnected?.call('Kesalahan koneksi media iCam365.');
          }
        },
      );

      for (final pkt in sctp.buildDcepOpenPackets()) {
        transport.send(pkt);
      }
      for (final pkt in sctp.buildAuthPackets(devicePassword, signal.key16)) {
        transport.send(pkt);
      }

      try {
        await _authCompleter!.future.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        if (!_stopped) {
          onDisconnected?.call('Timeout autentikasi kamera iCam365.');
        }
        return false;
      }
      if (_stopped) return false;

      _lastVideoFrameAt = DateTime.now();
      _watchdogTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        if (_stopped) return;
        if (DateTime.now().difference(_lastVideoFrameAt) >
            const Duration(seconds: 9)) {
          onDisconnected?.call('Stream iCam365 tidak mengirim frame (timeout).');
        }
      });

      return true;
    } catch (e) {
      if (!_stopped) {
        onDisconnected?.call('Gagal menyambung ke kamera iCam365: $e');
      }
      return false;
    }
  }

  void _handleSctpPacket(Uint8List packet) {
    final sctp = _sctp;
    final key16 = _key16;
    final transport = _transport;
    if (_stopped || sctp == null || key16 == null || transport == null) return;

    final result = sctp.ingestPacket(packet, key16);
    for (final ctrlPkt in result.controlResponses) {
      transport.send(ctrlPkt);
    }
    if (result.receivedData) {
      transport.send(sctp.buildSackPacket());
    }

    for (final msg in result.messages) {
      if (msg.sid == TangeSctpEngine.sidControl && msg.payload.length >= 8) {
        _handleControlMessage(msg.payload);
      } else if (msg.sid == TangeSctpEngine.sidVideo &&
          msg.payload.length > 16) {
        _handleVideoFrame(msg.payload);
      } else if (msg.sid == TangeSctpEngine.sidAudio &&
          msg.payload.length > 16) {
        _handleAudioFrame(msg.payload);
      }
    }
  }

  void _handleControlMessage(Uint8List plain) {
    final bd = ByteData.sublistView(plain);
    final cmd = bd.getUint32(0, Endian.little);
    final plen = bd.getUint32(4, Endian.little);

    if (cmd == TangeSctpEngine.cmdAuthResp) {
      final status = plen >= 4 && plain.length >= 12
          ? bd.getUint32(8, Endian.little)
          : 0;
      if (status != 0) {
        onAuthFailed?.call('Password perangkat iCam365 ditolak (kode $status).');
        if (_authCompleter != null && !_authCompleter!.isCompleted) {
          _authCompleter!.complete();
        }
        return;
      }

      if (_authCompleter != null && !_authCompleter!.isCompleted) {
        _authCompleter!.complete();
      }

      if (!_startedMedia) {
        _startedMedia = true;
        final sctp = _sctp;
        final key16 = _key16;
        final transport = _transport;
        if (sctp != null && key16 != null && transport != null) {
          for (final p in sctp.buildStartVideoPackets(key16)) {
            transport.send(p);
          }
          for (final p in sctp.buildStartAudioPackets(key16)) {
            transport.send(p);
          }
          final initialHd = _targetHdQuality && !progressiveHdUpgrade;
          _upgradedToHd = initialHd || !_targetHdQuality;
          for (final p in sctp.buildSetQualityPackets(initialHd, key16)) {
            transport.send(p);
          }
          _startMediaRetryTimer?.cancel();
          _startMediaRetryTimer = Timer(const Duration(milliseconds: 1500), () {
            final curSctp = _sctp;
            final curKey = _key16;
            final curTransport = _transport;
            if (_stopped ||
                _videoFrameCount > 0 ||
                curSctp == null ||
                curKey == null ||
                curTransport == null) {
              return;
            }
            for (final p in curSctp.buildStartVideoPackets(curKey)) {
              curTransport.send(p);
            }
            for (final p in curSctp.buildSetQualityPackets(_targetHdQuality, curKey)) {
              curTransport.send(p);
            }
          });
        }
      }
    }
  }

  void _triggerHdUpgradeIfNeeded() {
    if (_stopped || _upgradedToHd || !_targetHdQuality) return;
    _upgradedToHd = true;
    _hdUpgradeTimer?.cancel();
    _hdUpgradeTimer = null;
    setQuality(true);
  }

  void _handleVideoFrame(Uint8List plain) {
    final bd = ByteData.sublistView(plain);
    final codecId = bd.getUint16(0, Endian.little);
    final flags = bd.getUint16(2, Endian.little);
    final frameNo = bd.getUint32(4, Endian.little);
    final frameSize = bd.getUint32(8, Endian.little);
    final tsMs = bd.getUint32(12, Endian.little);

    final payloadLen = plain.length - 16;
    if (payloadLen <= 0) return;
    if (frameSize > 0 && payloadLen != frameSize) {
      return;
    }

    _lastVideoFrameAt = DateTime.now();
    _videoFrameCount++;
    if (_videoFrameCount == 1) {
      _startMediaRetryTimer?.cancel();
      _startMediaRetryTimer = null;
    }
    if (!_upgradedToHd && _targetHdQuality && progressiveHdUpgrade) {
      if (_videoFrameCount == 1) {
        _hdUpgradeTimer ??= Timer(
          const Duration(milliseconds: 2200),
          _triggerHdUpgradeIfNeeded,
        );
      } else if (_videoFrameCount >= 10) {
        _triggerHdUpgradeIfNeeded();
      }
    }

    final codec = switch (codecId) {
      TangeSctpEngine.codecH265 => VideoCodec.h265,
      TangeSctpEngine.codecH264 => VideoCodec.h264,
      _ => VideoCodec.h265,
    };

    final payload = Uint8List.fromList(plain.sublist(16));
    if (payload.isEmpty) return;

    final isKey = flags == 1;
    onVideoFrame?.call(
      FrameData(
        rawType: isKey ? 0x00 : 0x01,
        frameId: frameNo,
        frameType: isKey ? 0x00 : 0x01,
        frameRate: 15,
        timestamp: tsMs,
        codec: codec,
        payload: payload,
      ),
    );
  }

  void _handleAudioFrame(Uint8List plain) {
    final bd = ByteData.sublistView(plain);
    final codecId = bd.getUint16(0, Endian.little);
    if (codecId != TangeSctpEngine.codecPcma) return;
    final payload = Uint8List.fromList(plain.sublist(16));
    if (payload.isEmpty) return;

    onAudioFrame?.call(
      FrameData(
        rawType: 0x02,
        frameId: 0,
        frameType: 0x02,
        frameRate: 0,
        timestamp: 0,
        codec: VideoCodec.unknown,
        payload: payload,
      ),
    );
  }

  void setQuality(bool hd) {
    _targetHdQuality = hd;
    _upgradedToHd = true;
    _hdUpgradeTimer?.cancel();
    _hdUpgradeTimer = null;
    final sctp = _sctp;
    final key16 = _key16;
    final transport = _transport;
    if (_stopped || sctp == null || key16 == null || transport == null) return;
    for (final p in sctp.buildSetQualityPackets(hd, key16)) {
      transport.send(p);
    }
  }

  void sendControl(V380ControlCommand command) {
    final sctp = _sctp;
    final key16 = _key16;
    final transport = _transport;
    if (_stopped || sctp == null || key16 == null || transport == null) return;

    final int? ptzCode = switch (command) {
      V380ControlCommand.ptzStop => 0,
      V380ControlCommand.ptzUp => 1,
      V380ControlCommand.ptzDown => 2,
      V380ControlCommand.ptzLeft => 3,
      V380ControlCommand.ptzRight => 6,
      _ => null,
    };
    if (ptzCode == null) return;

    for (final p in sctp.buildPtzPackets(ptzCode, key16)) {
      transport.send(p);
    }
  }

  Future<void> stop() async {
    _stopped = true;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _hdUpgradeTimer?.cancel();
    _hdUpgradeTimer = null;
    _startMediaRetryTimer?.cancel();
    _startMediaRetryTimer = null;
    if (_authCompleter != null && !_authCompleter!.isCompleted) {
      _authCompleter!.complete();
    }

    final sctp = _sctp;
    final key16 = _key16;
    final transport = _transport;
    if (sctp != null && key16 != null && transport != null && _startedMedia) {
      try {
        for (final p in sctp.buildStopVideoPackets(key16)) {
          transport.send(p);
        }
        for (final p in sctp.buildStopAudioPackets(key16)) {
          transport.send(p);
        }
      } catch (_) {}
    }

    await _packetSub?.cancel();
    _packetSub = null;
    await _transport?.close();
    _transport = null;
    await _signaling?.sendHangupAndClose();
    _signaling = null;
  }
}
