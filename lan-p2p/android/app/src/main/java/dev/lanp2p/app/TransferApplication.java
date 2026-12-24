package dev.lanp2p.app;

import android.app.Application;

/** Activity, receiver and optional foreground service all live in the same process. */
public final class TransferApplication extends Application {
    private TransferCenter center;

    TransferCenter center() {
        if (center == null) center = new TransferCenter(this);
        return center;
    }
}
