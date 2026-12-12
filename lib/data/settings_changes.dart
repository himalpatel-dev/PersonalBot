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
  if (!old.gmailOn && next.gmailOn) await SyncPipeline.readGmailFromNow();

  if (old.digestOn != next.digestOn ||
      old.digestHour != next.digestHour ||
      old.digestMinute != next.digestMinute) {
    await scheduleDigest();
  }
}
