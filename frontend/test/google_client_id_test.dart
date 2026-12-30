import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/auth_service.dart';

void main() {
  test('Android is given the web client id of google-services.json', () {
    final services = jsonDecode(File('android/app/google-services.json').readAsStringSync()) as Map;
    final clients = (services['client'] as List).first['oauth_client'] as List;
    final web = clients.firstWhere((client) => client['client_type'] == 3)['client_id'];

    final ids = FirebaseAuthService.googleClientIds(isWeb: false, platform: TargetPlatform.android);
    expect(ids.serverClientId, web);
    expect(ids.clientId, isNull);
  });

  test('the web is given it as its own id, and no server id', () {
    final ids = FirebaseAuthService.googleClientIds(isWeb: true, platform: TargetPlatform.android);
    expect(ids.clientId, FirebaseAuthService.webClientId);
    expect(ids.serverClientId, isNull);
  });

  test('the iPhone keeps the ids of its own settings', () {
    final ids = FirebaseAuthService.googleClientIds(isWeb: false, platform: TargetPlatform.iOS);
    expect(ids.clientId, isNull);
    expect(ids.serverClientId, isNull);
  });
}
