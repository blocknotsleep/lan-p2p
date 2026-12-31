package dev.lanp2p.app;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.text.format.Formatter;

import java.util.Arrays;
import java.util.UUID;

/** Notifications carry only an opaque, single-use local job ID, never a pairing token. */
final class TransferNotices {
    static final String LIST = "dev.lanp2p.app.TRANSFERS";
    static final String ACCEPT = "accept", DECLINE = "decline", CANCEL = "cancel", STOP = "stop";
    static final int SERVICE_ID = 41;
    static final int SEND_ID = 43;
    private static final int ID = 42;
    private static final String ASK = "incoming", WORK = "progress", DONE = "finished", SERVICE = "receiver";
    private static final int FLAGS = PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT;
    private final Context app;
    private final NotificationManager manager;
    private final java.util.Map<String, long[]> recentDone = new java.util.HashMap<>();

    TransferNotices(Context app) {
        this.app = app;
        manager = app.getSystemService(NotificationManager.class);
        manager.createNotificationChannels(Arrays.asList(
                new NotificationChannel(ASK, "收件请求", NotificationManager.IMPORTANCE_HIGH),
                new NotificationChannel(WORK, "传输进度", NotificationManager.IMPORTANCE_LOW),
                new NotificationChannel(DONE, "传输完成", NotificationManager.IMPORTANCE_DEFAULT),
                new NotificationChannel(SERVICE, "后台接收", NotificationManager.IMPORTANCE_LOW)));
        // Process death invalidates every job. Never leave a stale accept button.
        for (var old : manager.getActiveNotifications()) {
            String channel = old.getNotification().getChannelId();
            if (ASK.equals(channel) || WORK.equals(channel)) manager.cancel(old.getTag(), old.getId());
        }
    }

    boolean allowed() {
        return (Build.VERSION.SDK_INT < 33 || app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                == PackageManager.PERMISSION_GRANTED) && manager.areNotificationsEnabled();
    }

    boolean canAsk() {
        return allowed() && manager.getNotificationChannel(ASK).getImportance() != NotificationManager.IMPORTANCE_NONE;
    }

    private PendingIntent openList() {
        Intent launch = new Intent(app, MainActivity.class).setAction(LIST)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        return PendingIntent.getActivity(app, 0, launch, FLAGS);
    }

    private Notification.Action action(String id, String verb, String label) {
        Intent intent = new Intent(app, TransferAction.class)
                .setData(new Uri.Builder().scheme("lan-transfer").authority(verb).appendPath(id).build());
        PendingIntent pending = PendingIntent.getBroadcast(app, 0, intent, FLAGS);
        Notification.Action.Builder builder = new Notification.Action.Builder(null, label, pending);
        if (Build.VERSION.SDK_INT >= 31) builder.setAuthenticationRequired(true);
        return builder.build();
    }

    private Notification.Builder base(String channel, String title, String message) {
        return new Notification.Builder(app, channel).setContentTitle(title).setContentText(message)
                .setSmallIcon(R.drawable.notification).setVisibility(Notification.VISIBILITY_PRIVATE)
                .setColor(0xff007aff).setContentIntent(openList()).setOnlyAlertOnce(true);
    }

    Notification listener() {
        return base(SERVICE, "局域互传 · 后台接收中", "仅接收已配对设备的请求 · 点按查看传输")
                .setOngoing(true).setShowWhen(false)
                .addAction(action("service", STOP, "停止后台接收")).build();
    }

    @SuppressLint("MissingPermission")
    private boolean post(String tag, Notification notification) {
        if (!allowed()) return false;
        try {
            if (tag == null) manager.notify(SEND_ID, notification);
            else manager.notify(tag, ID, notification);
            return true;
        } catch (SecurityException revoked) {
            return false;
        }
    }

    void clear(String id) {
        manager.cancel(id, ID);
    }

    boolean request(TransferCenter.Task task) {
        String detail = task.name + " · " + Formatter.formatShortFileSize(app, task.size);
        return canAsk() && post(task.id, base(ASK, task.peer + " 发来文件", detail)
                .setStyle(new Notification.BigTextStyle().bigText(detail))
                .setCategory(Notification.CATEGORY_MESSAGE).setTimeoutAfter(120000)
                .addAction(action(task.id, DECLINE, "拒绝"))
                .addAction(action(task.id, ACCEPT, "接受")).build());
    }

    Notification progressNotice(TransferCenter.Task task) {
        Notification.Builder b = base(WORK, task.title(), task.name + " · " + task.detail(app))
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setOngoing(true).setShowWhen(false)
                .setProgress(1000, task.permille(), task.indeterminate());
        if (task.cancellable()) b.addAction(action(task.id, CANCEL, "取消"));
        if (Build.VERSION.SDK_INT >= 31 && task.offer == null) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        }
        return b.build();
    }

    void progress(TransferCenter.Task task) {
        // Outbound progress replaces SendService's notification instead of duplicating it.
        post(task.offer == null ? null : task.id, progressNotice(task));
    }

    void sent() { manager.cancel(SEND_ID); }

    void finished(TransferCenter.Task task, Transfers.Published file, String title, String detail) {
        clear(task.id);
        long now = android.os.SystemClock.elapsedRealtime();
        String key = (file != null ? "in:" : "out:") + task.peer;
        long[] prev = recentDone.get(key);
        int count = (prev != null && now - prev[1] < 5000L) ? (int) prev[0] + 1 : 1;
        recentDone.put(key, new long[]{count, now});
        String finalTitle = count == 1 ? title : (file != null ? "已收到 " + task.peer + " 的 " + count + " 个文件" : "已发送 " + count + " 个文件给 " + task.peer);
        String finalDetail = count == 1 ? detail : task.name + " 等";
        Notification.Builder builder = base(DONE, finalTitle, finalDetail)
                .setStyle(new Notification.BigTextStyle().bigText(finalDetail)).setAutoCancel(true);
        if (file != null) {
            Intent view = new Intent(app, DownloadLocation.class)
                    .setDataAndType(file.uri(), Transfers.mime(new java.io.File(file.name())));
            builder.setContentIntent(PendingIntent.getActivity(app, 0, view, FLAGS));
        }
        post("done-" + key, builder.build());
    }
}
