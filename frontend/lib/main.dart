import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app/app.dart';
import 'services/account_watch.dart';
import 'services/api_config.dart';
import 'services/service_locator.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // FLOW-START 01 [Frontend]: App yahan se shuru hoti hai. Sab se pehle Firebase (login system).
  //   Agla: 02, main.dart
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  // Read saved preferences before the first frame, so the app opens in the
  // theme and text size the user last chose rather than flashing the default.
  // FLOW-START 02 [Frontend]: Phone mein save settings parhna (theme, text size).
  //   Agla: 03, main.dart
  await Services.prefs.load();
  AccountWatch.start();
  // Applies a saved backend address and, in debug builds, checks in the
  // background that something answers there. Never blocks the first frame.
  // FLOW-START 03 [Frontend]: Backend server ka address dhoondna.
  //   Agla: 04, main.dart
  ApiConfig.init();
  // FLOW-START 04 [Frontend]: Pehli screen dikhana (Splash).
  //   Agla: 05, splash_screen.dart
  runApp(const MakharijProApp());
}
