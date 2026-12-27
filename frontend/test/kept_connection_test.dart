import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/errors/app_exception.dart';
import 'package:frontend/services/api_client.dart';
import 'package:frontend/services/api_config.dart';
import 'package:frontend/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A server that notes which connection each request came over.
class _Server {
  _Server(this.http) {
    http.listen((request) async {
      if (request.uri.path != '/health') ports.add(request.connectionInfo!.remotePort);
      if (request.uri.path == '/cut' && cuts-- > 0) {
        (await request.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      request.response.write('{"analysis_version": "test"}');
      await request.response.close();
    });
  }
  final HttpServer http;
  final ports = <int>[];
  int cuts = 0;
}

void main() {
  late HttpOverrides? previous;
  late _Server server;

  setUp(() async {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
    server = _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    SharedPreferences.setMockInitialValues({'pref.dev.backendBaseUrl': 'http://127.0.0.1:${server.http.port}'});
    await Services.prefs.load();
    ApiConfig.init();
    expect(await ApiConfig.ensureReachable(force: true), isTrue);
    expect(ApiConfig.baseUrl, 'http://127.0.0.1:${server.http.port}');
  });
  tearDown(() async {
    await server.http.close(force: true);
    HttpOverrides.global = previous;
  });

  const client = ApiClient();

  test('what is read goes over one connection', () async {
    for (var i = 0; i < 4; i++) {
      await client.get('/page', authRequired: false);
    }
    await client.getBytes('/clip');
    expect(server.ports, hasLength(5));
    expect(server.ports.toSet(), hasLength(1));
  });

  test('a connection that broke is replaced, and the page still opens', () async {
    await client.get('/page', authRequired: false);
    server.cuts = 1;
    await client.get('/cut', authRequired: false);
    server.cuts = 1;
    expect(await client.getBytes('/cut'), isNotNull);
    expect(server.ports.toSet().length, greaterThan(1));
  });

  test('what is written has its own connection, and is not sent twice', () async {
    await client.get('/page', authRequired: false);
    await client.postForm('/note', authRequired: false);
    expect(server.ports.toSet(), hasLength(2));
    server.cuts = 1;
    await expectLater(client.postForm('/cut', authRequired: false), throwsA(isA<AppException>()));
    expect(server.ports, hasLength(3));
  });
}
