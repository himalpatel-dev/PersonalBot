import 'package:shared_preferences/shared_preferences.dart';
import 'package:taskbot_mms/taskbot_mms.dart';

import '../auth/google_auth.dart';
import '../background/background.dart' show kBgResultKey;
import '../background/run_log.dart';
import '../notify/notification_service.dart';
import '../pipeline/activity_log.dart';
import '../pipeline/review_store.dart';
import '../pipeline/sync_pipeline.dart';

/// Everything TaskBot saved on this phone about your messages.
class LocalData {
  /// Deletes it all: the activity list, tasks waiting for review, the
  /// background log, saved chat messages and TaskBot's notifications.
  ///
  /// Kept: your settings, and the list of message ids TaskBot already
  /// checked (ids and fingerprints only, no text), so nothing is checked
  /// and added to Calendar twice. Events already in Calendar stay there.
  static Future<void> deleteAll() async {
    await ActivityLog.clear();
    await ReviewStore.clear();
    await RunLog.clear();
    await SharedPreferencesAsync().remove(kBgResultKey);
    try {
      await TaskbotMms.clearChats();
    } catch (_) {}
    await NotificationService.cancelAll();
  }

  /// Sign out: removes TaskBot's Google access, then deletes the data.
  /// Returns false if Google couldn't be reached to remove the access.
  static Future<bool> signOutAndDelete() async {
    final revoked = await GoogleAuth.signOut();
    await SyncPipeline.forgetGmail();
    await deleteAll();
    return revoked;
  }
}
