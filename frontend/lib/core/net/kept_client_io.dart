import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// A client that keeps its connection to the server open between requests.
///
/// Opening one to the server in the cloud was measured at 0.6 to 4.4 seconds from
/// Pakistan (2026-12-28), and an answer over one already open at 0.1 to 0.35. A
/// minute rather than the usual 15 seconds: people read a page for longer than that.
http.Client keptClient() => IOClient(HttpClient()..idleTimeout = const Duration(minutes: 1));
