package dev.lanp2p.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;

/** Non-exported. Only a live, matching task may be acted on. */
public final class TransferAction extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        Uri data = intent.getData();
        if (data == null || !"lan-transfer".equals(data.getScheme())) return;
        String id = data.getLastPathSegment();
        if (id == null || data.getAuthority() == null) return;
        TransferCenter.get(context).act(id, data.getAuthority());
    }
}
