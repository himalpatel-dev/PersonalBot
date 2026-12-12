package com.personal.taskbot.mms;

import android.app.NotificationManager;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;

import androidx.annotation.NonNull;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Reads received messages from Android's MMS inbox (content://mms/inbox).
 * Google Messages keeps RCS chat messages there, not in the SMS inbox.
 * Only the sender, times and text are read; pictures are ignored.
 * Also hands over the chats saved by {@link ChatNotificationListener}.
 */
public class TaskbotMmsPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    /** PduHeaders.FROM: the "from" row in content://mms/ID/addr. */
    private static final int ADDR_FROM = 137;
    private static final String TAG = "TaskbotMms";

    private MethodChannel channel;
    private Context context;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "taskbot/mms");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "inbox":
                inbox(call, result);
                return;
            case "chats":
                worker.execute(() -> {
                    List<Map<String, Object>> rows = new ArrayList<>();
                    for (JSONObject o : ChatQueue.readAll(context)) {
                        Map<String, Object> row = new HashMap<>();
                        row.put("time", o.optLong("time"));
                        row.put("from", o.optString("from"));
                        row.put("text", o.optString("text"));
                        rows.add(row);
                    }
                    main.post(() -> result.success(rows));
                });
                return;
            case "hasNotificationAccess":
                result.success(hasNotificationAccess());
                return;
            case "openNotificationAccess":
                openNotificationAccess();
                result.success(null);
                return;
            default:
                result.notImplemented();
        }
    }

    private ComponentName listener() {
        return new ComponentName(context, ChatNotificationListener.class);
    }

    private boolean hasNotificationAccess() {
        if (Build.VERSION.SDK_INT >= 27) {
            NotificationManager nm = context.getSystemService(NotificationManager.class);
            return nm != null && nm.isNotificationListenerAccessGranted(listener());
        }
        String on = Settings.Secure.getString(
                context.getContentResolver(), "enabled_notification_listeners");
        return on != null && on.contains(listener().flattenToString());
    }

    /** Opens Android's "Notification access" page (TaskBot's own, if possible). */
    private void openNotificationAccess() {
        Intent intent;
        if (Build.VERSION.SDK_INT >= 30) {
            intent = new Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS);
            intent.putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                    listener().flattenToString());
        } else {
            intent = new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS);
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            context.startActivity(intent);
        } catch (Exception e) {
            context.startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        }
    }

    private void inbox(MethodCall call, MethodChannel.Result result) {
        Number since = call.argument("sinceMs");
        Number limit = call.argument("limit");
        final long sinceMs = since == null ? 0 : since.longValue();
        final int max = limit == null ? 500 : limit.intValue();
        // Reading the provider can be slow: keep it off the main thread.
        worker.execute(() -> {
            try {
                List<Map<String, Object>> rows = readInbox(sinceMs, max);
                main.post(() -> result.success(rows));
            } catch (SecurityException e) {
                main.post(() -> result.error("permission", e.getMessage(), null));
            } catch (Exception e) {
                main.post(() -> result.error("failed", e.toString(), null));
            }
        });
    }

    private List<Map<String, Object>> readInbox(long sinceMs, int max) {
        ContentResolver cr = context.getContentResolver();
        List<Map<String, Object>> rows = new ArrayList<>();
        // For checking with "adb logcat -s TaskbotMms": ids and times only.
        StringBuilder seen = new StringBuilder();
        // MMS dates are in seconds. ">=" may return a message from the same
        // second again; the Dart side drops anything not newer than sinceMs.
        try (Cursor c = cr.query(
                Uri.parse("content://mms/inbox"),
                new String[]{"_id", "date", "date_sent"},
                "date >= ?",
                new String[]{String.valueOf(sinceMs / 1000)},
                "date ASC")) {
            if (c == null) {
                Log.d(TAG, "inbox since " + sinceMs + ": no cursor");
                return rows;
            }
            while (c.moveToNext() && rows.size() < max) {
                long id = c.getLong(0);
                String text = readText(cr, id);
                boolean hasText = text != null && !text.trim().isEmpty();
                seen.append(' ').append(id).append('@').append(c.getLong(1))
                        .append(hasText ? "" : "(no text)");
                if (!hasText) continue;
                Map<String, Object> row = new HashMap<>();
                row.put("date", c.getLong(1) * 1000L);
                row.put("dateSent", c.isNull(2) ? 0L : c.getLong(2) * 1000L);
                row.put("from", readFrom(cr, id));
                row.put("text", text);
                rows.add(row);
            }
        }
        Log.d(TAG, "inbox since " + sinceMs + ":" + (seen.length() == 0 ? " none" : seen));
        return rows;
    }

    /** All text/plain parts of message [id], joined with new lines. */
    static String readText(ContentResolver cr, long id) {
        StringBuilder sb = new StringBuilder();
        try (Cursor p = cr.query(
                Uri.parse("content://mms/part"),
                new String[]{"_id", "ct", "text", "_data"},
                "mid = ?",
                new String[]{String.valueOf(id)},
                null)) {
            if (p == null) return null;
            while (p.moveToNext()) {
                if (!"text/plain".equals(p.getString(1))) continue;
                String part = p.isNull(3)
                        ? p.getString(2)
                        : readPartFile(cr, p.getLong(0)); // long texts are in a file
                if (part == null) continue;
                if (sb.length() > 0) sb.append('\n');
                sb.append(part);
            }
        }
        return sb.toString();
    }

    private static String readPartFile(ContentResolver cr, long partId) {
        try (InputStream in = cr.openInputStream(Uri.parse("content://mms/part/" + partId))) {
            if (in == null) return null;
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return out.toString(StandardCharsets.UTF_8.name());
        } catch (Exception e) {
            return null;
        }
    }

    private String readFrom(ContentResolver cr, long id) {
        try (Cursor a = cr.query(
                Uri.parse("content://mms/" + id + "/addr"),
                new String[]{"address"},
                "type = ?",
                new String[]{String.valueOf(ADDR_FROM)},
                null)) {
            if (a != null && a.moveToFirst()) {
                String address = a.getString(0);
                if (address != null && !address.isEmpty()
                        && !"insert-address-token".equals(address)) {
                    return address;
                }
            }
        }
        return "Unknown sender";
    }
}
