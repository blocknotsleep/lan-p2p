package dev.lanp2p.app;

import android.app.Service;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.widget.Toast;

/** Protect only the explicitly confirmed outbound transfer, including remote approval.
 * No polling, pairing or sticky restart. The optional receiver has a separate lifecycle.
 */
public final class SendService extends Service {
    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        TransferCenter center = TransferCenter.get(this);
        TransferCenter.Task task = center.outgoing();
        if (task == null || intent == null || !task.id.equals(intent.getStringExtra("job"))) {
            stopSelfResult(startId);
            return START_NOT_STICKY;
        }
        try {
            // This FGS is allowed without POST_NOTIFICATIONS; Android decides
            // whether to display it in the notification drawer.
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(TransferNotices.SEND_ID, center.notices.progressNotice(task),
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
            } else {
                startForeground(TransferNotices.SEND_ID, center.notices.progressNotice(task));
            }
        } catch (RuntimeException unavailable) {
            if (!center.shareServiceUnavailable(task)) {
                Toast.makeText(this, "请保持应用在前台，直至发送完成", Toast.LENGTH_SHORT).show();
            }
            stopSelfResult(startId);
            return START_NOT_STICKY;
        }
        center.shareServiceReady(task);
        return START_NOT_STICKY;
    }

    @Override public IBinder onBind(Intent intent) { return null; }

    @Override public void onDestroy() {
        stopForeground(STOP_FOREGROUND_REMOVE);
        super.onDestroy();
    }
}
