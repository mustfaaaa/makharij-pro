import 'dart:async';

import '../../../../core/base_list_cubit.dart';
import '../../../../models/notification_item.dart';
import '../../../../services/service_locator.dart';

class NotificationsCubit extends BaseListCubit<NotificationItem> {
  @override
  Future<List<NotificationItem>> fetch() async {
    final items = await Services.notification.getNotifications();
    final uid = Services.auth.currentUser?.uid;
    final seen = Services.prefs.seenNotifications(uid);
    // New on this visit, and not on the next.
    unawaited(Services.prefs.setSeenNotifications(uid, [for (final n in items) n.id]));
    return [for (final n in items) n.copyWith(isRead: seen.contains(n.id))];
  }
}
