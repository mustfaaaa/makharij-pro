import '../dummy/dummy_notifications.dart';
import '../models/notification_item.dart';
import 'api_client.dart';
import 'server_cache.dart';

abstract class NotificationService {
  Future<List<NotificationItem>> getNotifications();
}

class DummyNotificationService implements NotificationService {
  @override
  Future<List<NotificationItem>> getNotifications() async {
    await Future.delayed(const Duration(milliseconds: 500));
    return List.unmodifiable(dummyNotifications);
  }
}

class ApiNotificationService implements NotificationService {
  final ApiClient _client;
  ApiNotificationService([this._client = const ApiClient()]);

  // Home asks, to say on the bell that there is something new, and then the page.
  late final CachedValue<Map<String, dynamic>> _latest = CachedValue(() => _client.get('/api/v1/notifications'));

  @override
  Future<List<NotificationItem>> getNotifications() async {
    final json = await _latest.get();
    final notifications = (json['notifications'] as List).cast<Map<String, dynamic>>();
    return notifications.map(NotificationItem.fromJson).toList();
  }
}
