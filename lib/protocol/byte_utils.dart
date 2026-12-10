import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

void writeUint32LE(Uint8List buf, int offset, int value) {
  buf[offset] = value & 0xFF;
  buf[offset + 1] = (value >> 8) & 0xFF;
  buf[offset + 2] = (value >> 16) & 0xFF;
  buf[offset + 3] = (value >> 24) & 0xFF;
}

void writeUint16LE(Uint8List buf, int offset, int value) {
  buf[offset] = value & 0xFF;
  buf[offset + 1] = (value >> 8) & 0xFF;
}

int readUint32LE(Uint8List buf, int offset) {
  return (buf[offset] |
          (buf[offset + 1] << 8) |
          (buf[offset + 2] << 16) |
          (buf[offset + 3] << 24)) &
      0xFFFFFFFF;
}

int readInt32LE(Uint8List buf, int offset) {
  final u = readUint32LE(buf, offset);
  return u >= 0x80000000 ? u - 0x100000000 : u;
}

int readUint16LE(Uint8List buf, int offset) {
  return buf[offset] | (buf[offset + 1] << 8);
}

int readUint64LE(Uint8List buf, int offset) {
  final bd = ByteData.sublistView(buf, offset, offset + 8);
  return bd.getUint64(0, Endian.little);
}

class BufferedSocketReader {
  final Socket _socket;
  final Queue<Uint8List> _chunks = Queue<Uint8List>();
  int _headOffset = 0;
  int _bufferedBytes = 0;
  bool _closed = false;
  Object? _error;
  Completer<void>? _waiter;
  late final StreamSubscription<Uint8List> _sub;

  BufferedSocketReader(this._socket) {
    _sub = _socket.listen(
      (chunk) {
        if (chunk.isEmpty) return;
        _chunks.add(chunk);
        _bufferedBytes += chunk.length;
        _wakeWaiter();
      },
      onError: (Object err) {
        _error = err;
        _closed = true;
        _wakeWaiter();
      },
      onDone: () {
        _closed = true;
        _wakeWaiter();
      },
      cancelOnError: false,
    );
  }

  bool get isClosed => _closed;
  Object? get error => _error;
  int get bufferedBytes => _bufferedBytes;

  void _wakeWaiter() {
    final w = _waiter;
    if (w != null && !w.isCompleted) {
      _waiter = null;
      w.complete();
    }
  }

  Future<bool> _waitForBytes(int minBytes, DateTime deadline) async {
    while (_bufferedBytes < minBytes) {
      if (_closed) return false;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return false;

      final waiter = Completer<void>();
      _waiter = waiter;
      try {
        await waiter.future.timeout(remaining);
      } on TimeoutException {
        if (identical(_waiter, waiter)) {
          _waiter = null;
        }
        return _bufferedBytes >= minBytes;
      }
    }
    return true;
  }

  int _popByte() {
    final first = _chunks.first;
    final b = first[_headOffset++];
    _bufferedBytes--;
    if (_headOffset >= first.length) {
      _chunks.removeFirst();
      _headOffset = 0;
    }
    return b;
  }

  Uint8List _takeUpTo(int count) {
    final take = count < _bufferedBytes ? count : _bufferedBytes;
    final out = Uint8List(take);
    int outOffset = 0;
    while (outOffset < take) {
      final first = _chunks.first;
      final avail = first.length - _headOffset;
      final needed = take - outOffset;
      final copyLen = avail < needed ? avail : needed;
      out.setRange(outOffset, outOffset + copyLen, first, _headOffset);
      outOffset += copyLen;
      _headOffset += copyLen;
      _bufferedBytes -= copyLen;
      if (_headOffset >= first.length) {
        _chunks.removeFirst();
        _headOffset = 0;
      }
    }
    return out;
  }

  Future<int?> readByte({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    if (!await _waitForBytes(1, deadline)) return null;
    return _popByte();
  }

  Future<Uint8List?> readExact(
    int count, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (count == 0) return Uint8List(0);
    final deadline = DateTime.now().add(timeout);
    if (!await _waitForBytes(count, deadline)) {
      return null;
    }
    return _takeUpTo(count);
  }

  Future<Uint8List?> readSome({
    int maxBytes = 32768,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    if (!await _waitForBytes(1, deadline)) {
      return null;
    }
    return _takeUpTo(maxBytes);
  }

  Future<Uint8List?> readAvailableAtLeast(
    int minBytes, {
    int maxBytes = 4096,
    Duration timeout = const Duration(seconds: 5),
    Duration settleDelay = const Duration(milliseconds: 25),
  }) async {
    final deadline = DateTime.now().add(timeout);
    if (!await _waitForBytes(minBytes, deadline)) {
      return _bufferedBytes > 0 ? _takeUpTo(maxBytes) : null;
    }
    // Give trailing bytes of the same TCP response a brief window to arrive.
    final settleDeadline = DateTime.now().add(settleDelay);
    while (_bufferedBytes < maxBytes &&
        !_closed &&
        DateTime.now().isBefore(settleDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return _takeUpTo(maxBytes);
  }

  Future<void> dispose() async {
    _closed = true;
    _wakeWaiter();
    await _sub.cancel();
  }
}
