package dev.lanp2p.app;

import android.app.Service;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.widget.Toast;

/** User-started, user-stoppable LAN device connection. No boot or restart receiver. */
public final class ReceiveService extends Service {
    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        TransferCenter center = TransferCenter.get(this);
        try {
            if (!center.notices.canAsk()) {
                stopSelf();
                return START_NOT_STICKY;
            }
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(TransferNotices.SERVICE_ID, center.notices.listener(),
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
            } else {
                startForeground(TransferNotices.SERVICE_ID, center.notices.listener());
            }
            center.serviceRunning(true);
        } catch (RuntimeException unavailable) {
            Toast.makeText(this, "后台接收不可用，请保持应用在前台", Toast.LENGTH_LONG).show();
            stopSelf();
        }
        return START_NOT_STICKY;
    }

    @Override public IBinder onBind(Intent intent) { return null; }

    @Override public void onDestroy() {
        TransferCenter.get(this).serviceRunning(false);
        stopForeground(STOP_FOREGROUND_REMOVE);
        super.onDestroy();
    }
}
