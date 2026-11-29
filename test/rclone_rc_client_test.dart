import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rclone_android/services/native_bridge.dart';
import 'package:rclone_android/services/rclone_rc_client.dart';

class _RecordingBridge extends NativeBridge {
  int users = 0;
  int acquisitions = 0;

  @override
  Future<T> withRcd<T>(Future<T> Function() operation) async {
    users++;
    acquisitions++;
    try {
      return await operation();
    } finally {
      users--;
    }
  }
}

void main() {
  test(
    'an asynchronous job holds the daemon from start to completion',
    () async {
      final bridge = _RecordingBridge();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      final activeUsers = <int>[];
      var statusChecks = 0;
      server.listen((request) async {
        await request.drain<void>();
        final path = request.uri.path;
        requests.add(path);
        activeUsers.add(bridge.users);
        final payload = switch (path) {
          '/operations/copyfile' => {'jobid': 1},
          '/core/stats' => {'bytes': 1, 'totalBytes': 2},
          '/job/status' => {'finished': ++statusChecks == 2, 'success': true},
          _ => {'error': 'unexpected request'},
        };
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(payload));
        await request.response.close();
      });
      final client = RcloneRcClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
        user: 'test',
        pass: 'test',
        native: bridge,
      );

      await client.callAsync('operations/copyfile', {}, onProgress: (_, _) {});

      expect(requests, [
        '/operations/copyfile',
        '/job/status',
        '/core/stats',
        '/job/status',
      ]);
      expect(activeUsers, everyElement(1));
      expect(bridge.acquisitions, 1);
      expect(bridge.users, 0);
    },
  );
}
