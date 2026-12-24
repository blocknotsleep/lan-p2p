package dev.lanp2p.app;

import android.app.Activity;
import android.app.Instrumentation;
import android.net.nsd.NsdManager;
import android.os.Bundle;

import org.json.JSONObject;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Optional on-device regression for an already paired Mac. Only the in-memory monitor
 * is given a dead endpoint. No changes to Wi-Fi, app credentials or OS permissions.
 */
public final class DiscoveryProbe extends Instrumentation {
    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        start();
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        int code = Activity.RESULT_CANCELED;
        try {
            exercise(result);
            code = Activity.RESULT_OK;
        } catch (Exception e) {
            result.putString("failure", e.getClass().getSimpleName());
        }
        finish(code, result);
    }

    private void exercise(Bundle result) throws Exception {
        Transfers transfers = new Transfers(getTargetContext(), (done, total) -> {});
        JSONObject query = new JSONObject().put("op", "status");
        JSONObject peer = transfers.call(query);
        if (!peer.getBoolean("paired")) throw new IllegalStateException("Pair the test phone first");
        String tag = peer.getString("peerTag");
        long expiry = peer.getLong("expires");
        AtomicBoolean searched = new AtomicBoolean();
        AtomicReference<String> recovered = new AtomicReference<>();
        CountDownLatch done = new CountDownLatch(1);
        PresenceMonitor monitor = new PresenceMonitor(transfers,
                getTargetContext().getSystemService(NsdManager.class), (state, address) -> {
                    switch (state) {
                        case SEARCHING -> searched.set(true);
                        case ONLINE, PENDING -> {
                            recovered.set(address);
                            done.countDown();
                        }
                        case EXPIRED, DENIED -> done.countDown();
                        default -> { }
                    }
                });
        try {
            runOnMainSync(() -> monitor.start("127.0.0.1:1", expiry, tag));
            done.await(22, TimeUnit.SECONDS);
        } finally {
            runOnMainSync(monitor::close);
        }
        JSONObject after = transfers.call(query);
        boolean same = tag.equals(after.getString("peerTag")) && expiry == after.getLong("expires");
        boolean online = recovered.get() != null && recovered.get().equals(after.getString("address"));
        result.putString("searched", Boolean.toString(searched.get()));
        result.putString("authenticated", Boolean.toString(online));
        result.putString("unchangedGrant", Boolean.toString(same));
        if (!same || !searched.get() || !online) throw new IllegalStateException("No verified recovery");
    }
}
