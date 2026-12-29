package com.personal.taskbot.mms;

import android.app.NotificationManager;
import android.content.ContentResolver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.CalendarContract;
import android.provider.Settings;
import android.util.Log;

import androidx.annotation.NonNull;

import org.json.JSONObject;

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
 * Hands over the SMS and chat messages saved by
 * {@link ChatNotificationListener}, opens Android's "Notification access"
 * page, and encrypts saved data ({@link Vault}). TaskBot has no SMS
 * permission: it reads new messages only from their notifications.
 */
public class TaskbotMmsPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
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
            case "setListening":
                final Boolean on = call.argument("on");
                worker.execute(() -> {
                    ChatQueue.setEnabled(context, on == null || on);
                    main.post(() -> result.success(null));
                });
                return;
            case "clearChats":
                worker.execute(() -> {
                    ChatQueue.clear(context);
                    main.post(() -> result.success(null));
                });
                return;
            case "syncCalendar":
                result.success(syncCalendar());
                return;
            case "seal":
            case "open":
                crypt(call, result);
                return;
            case "readSecret":
            case "writeSecret":
            case "deleteSecret":
                secret(call, result);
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

    /**
     * Asks Android to download calendar changes now, so a calendar app that
     * reads Android's calendar (like Samsung Calendar) shows an event TaskBot
     * just added right away, not at its next sync. No permission needed;
     * if Android ignores it, the calendar app still syncs later by itself.
     */
    private boolean syncCalendar() {
        try {
            Bundle extras = new Bundle();
            extras.putBoolean(ContentResolver.SYNC_EXTRAS_MANUAL, true);
            extras.putBoolean(ContentResolver.SYNC_EXTRAS_EXPEDITED, true);
            ContentResolver.requestSync(null, CalendarContract.AUTHORITY, extras);
            return true;
        } catch (Exception e) {
            Log.w("TaskbotMms", "could not request a calendar sync: " + e);
            return false;
        }
    }

    /** Encrypts ("seal") or decrypts ("open") a list of texts in one call. */
    private void crypt(MethodCall call, MethodChannel.Result result) {
        final boolean seal = "seal".equals(call.method);
        final List<String> in = call.argument("texts");
        worker.execute(() -> {
            try {
                List<String> out = new ArrayList<>();
                if (in != null) {
                    for (String s : in) {
                        out.add(seal ? Vault.seal(context, s) : Vault.open(context, s));
                    }
                }
                main.post(() -> result.success(out));
            } catch (Exception e) {
                main.post(() -> result.error("vault", e.toString(), null));
            }
        });
    }

    /** Reads, saves or deletes one secret ({@link Secrets}). */
    private void secret(MethodCall call, MethodChannel.Result result) {
        final String method = call.method;
        final String name = call.argument("name");
        final String value = call.argument("value");
        if (name == null || name.isEmpty()) {
            result.error("secret", "no name", null);
            return;
        }
        worker.execute(() -> {
            try {
                String out = null;
                switch (method) {
                    case "readSecret":
                        out = Secrets.read(context, name);
                        break;
                    case "writeSecret":
                        Secrets.write(context, name, value == null ? "" : value);
                        break;
                    default:
                        Secrets.delete(context, name);
                }
                final String reply = out;
                main.post(() -> result.success(reply));
            } catch (Exception e) {
                main.post(() -> result.error("secret", e.toString(), null));
            }
        });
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
}
