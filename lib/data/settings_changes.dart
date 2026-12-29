import 'package:taskbot_mms/taskbot_mms.dart';

import '../background/background.dart';
import '../background/digest.dart';
import '../pipeline/sync_pipeline.dart';
import 'app_settings.dart';

/// Saves new settings and does what each change needs.
Future<void> saveSettings(AppSettings old, AppSettings next) async {
  await next.save();

  // Resumed: catch up now, but on at most the last 2 days of SMS.
  if (old.paused && !next.paused) {
    await SyncPipeline.limitSmsCatchUp(const Duration(days: 2));
    await runBackgroundSyncNow();
  }
  // Turned back on: messages that came while it was off are never read.
  if (!old.smsOn && next.smsOn) await SyncPipeline.readSmsFromNow();
  // Off: stop saving messages from notifications, and delete saved ones.
  if (old.smsOn != next.smsOn) await syncMessageListener(next);
  if (!old.gmailOn && next.gmailOn) await SyncPipeline.readGmailFromNow();

  if (old.digestOn != next.digestOn ||
      old.digestHour != next.digestHour ||
      old.digestMinute != next.digestMinute) {
    await scheduleDigest();
  }
}

/// Tells the Android notification listener whether to save messages
/// (it can't read the app's settings itself). Called on every app start too.
Future<void> syncMessageListener(AppSettings s) async {
  try {
    await TaskbotMms.setListening(s.smsOn);
  } catch (_) {}
}
