import 'dart:io';
import 'dart:typed_data';
import 'package:cctv380_pro/protocol/byte_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BufferedSocketReader.readExact handles fragmented TCP writes cleanly', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final client = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    final reader = BufferedSocketReader(client);

    final serverSocket = await server.first;
    final expected = Uint8List.fromList(List.generate(500, (i) => i & 0xFF));

    // Send 500 bytes across 5 separate 100-byte TCP chunks with 10ms delays
    final sendFuture = Future<void>.microtask(() async {
      for (int off = 0; off < 500; off += 100) {
        serverSocket.add(Uint8List.sublistView(expected, off, off + 100));
        await serverSocket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });

    final actual = await reader.readExact(
      500,
      timeout: const Duration(seconds: 2),
    );
    expect(actual, isNotNull);
    expect(actual!.length, 500);
    expect(actual, equals(expected));

    await sendFuture;
    await reader.dispose();
    client.destroy();
    serverSocket.destroy();
    await server.close();
  });
}
