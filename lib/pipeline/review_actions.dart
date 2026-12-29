import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import '../background/background.dart';
import '../notify/notification_service.dart';
import '../system/logs.dart';
import 'review_store.dart';
import 'sync_pipeline.dart';

/// Button ids on the "Add this to Calendar?" notification.
const kActionAdd = 'add';
const kActionDismiss = 'dismiss';

/// A notification button was tapped while the app is open.
void onNotificationResponse(NotificationResponse r) {
  final id = r.payload;
  final action = r.actionId;
  // Tapping the notification itself (not a button) just opens the app.
  if (id == null || action == null) return;
  ReviewActions.apply(id, action, allowUi: true);
}

/// A notification button was tapped while the app is closed.
/// Like the SMS handler, Android only gives a few seconds here,
/// so the real work is handed to a WorkManager job.
@pragma('vm:entry-point')
void onNotificationResponseBackground(NotificationResponse r) async {
  quietLogsInRelease();
  DartPluginRegistrant.ensureInitialized();
  final id = r.payload;
  final action = r.actionId;
  if (id == null || action == null) return;
  try {
    await Workmanager().initialize(callbackDispatcher);
    await Workmanager().registerOneOffTask(
      'review_$id',
      kReviewActionTask,
      inputData: {'id': id, 'action': action},
      constraints: Constraints(
        networkType: action == kActionAdd ? NetworkType.connected : null,
      ),
      existingWorkPolicy: ExistingWorkPolicy.replace,
      expedited: true,
      outOfQuotaPolicy: OutOfQuotaPolicy.runAsNonExpeditedWorkRequest,
    );
  } catch (e) {
    debugPrint('TaskBot: could not queue review job ($e), doing it now');
    await ReviewActions.apply(id, action, allowUi: false);
  }
}

class ReviewActions {
  /// Adds or dismisses a review task.
  /// Returns false if it should be tried again later (e.g. no internet).
  static Future<bool> apply(
    String id,
    String action, {
    required bool allowUi,
  }) async {
    final entry = await ReviewStore.get(id);
    if (entry == null) return true; // already handled

    if (action == kActionDismiss) {
      await ReviewStore.remove(id);
      await NotificationService.cancel(
        NotificationService.reviewNotificationId(id),
      );
      return true;
    }
    if (action != kActionAdd) return true;

    final result = await SyncPipeline.addReviewedTask(entry, allowUi: allowUi);
    switch (result) {
      case AddResult.added:
      case AddResult.alreadyInCalendar:
        await ReviewStore.remove(id);
        await NotificationService.cancel(
          NotificationService.reviewNotificationId(id),
        );
        return true;
      case AddResult.tryLater:
        return false;
      case AddResult.failed:
        await NotificationService.showNotice(
          title: 'TaskBot: could not add task',
          body: '"${entry.task.title}". Open TaskBot to try again.',
        );
        return true;
    }
  }
}
