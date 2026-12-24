package dev.lanp2p.app;

import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Build;
import android.os.Handler;

import java.net.InetAddress;
import java.util.ArrayDeque;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.function.Consumer;

/** One bounded NSD browse. All mutable state and the result callback run on the main thread. */
final class ComputerSearch implements NsdManager.DiscoveryListener {
    private static final String TYPE = "_lanp2p._tcp.";
    private static final int WINDOW_MS = 6000;
    private static final int MAX_INSTANCES = 6;

    private final Handler ui;
    private final NsdManager manager;
    private final String tag;
    private final Set<String> skip;
    private final ArrayDeque<NsdServiceInfo> pending = new ArrayDeque<>();
    private final Set<String> seen = new HashSet<>();
    private final Runnable timeout = () -> finish(null);
    private Consumer<String> result;
    private Resolver active;

    ComputerSearch(Handler ui, NsdManager manager, String tag, Set<String> skip) {
        this.ui = ui;
        this.manager = manager;
        this.tag = tag;
        this.skip = skip;
    }

    void start(Consumer<String> callback) {
        result = callback;
        ui.postDelayed(timeout, WINDOW_MS);
        try {
            manager.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, this);
        } catch (RuntimeException unavailable) {
            // NSD is optional. The last known address and manual entry still work.
            finish(null);
        }
    }

    private void finish(String endpoint) {
        if (result == null) return;
        Consumer<String> callback = result;
        close();
        callback.accept(endpoint);
    }

    void close() {
        if (result == null) return;
        result = null;
        ui.removeCallbacks(timeout);
        if (active != null && Build.VERSION.SDK_INT >= 34) {
            try {
                manager.stopServiceResolution(active);
            } catch (RuntimeException alreadyStopped) {
                // The framework may already have completed resolution.
            }
        }
        active = null;
        pending.clear();
        try {
            manager.stopServiceDiscovery(this);
        } catch (RuntimeException alreadyStopped) {
            // Includes start failure or a revoked local network permission.
        }
    }

    @Override public void onServiceFound(NsdServiceInfo info) {
        ui.post(() -> {
            if (result == null || seen.size() >= MAX_INSTANCES
                    || !DiscoveryEndpoint.matches(tag, info.getServiceName())
                    || !seen.add(info.getServiceName())) return;
            pending.add(info);
            next();
        });
    }

    @Override public void onServiceLost(NsdServiceInfo info) {
        ui.post(() -> {
            if (result == null) return;
            String name = info.getServiceName();
            pending.removeIf(s -> s.getServiceName().equals(name));
            if (active != null && active.name.equals(name)) active.lost = true;
        });
    }

    @Override public void onDiscoveryStarted(String type) {}
    @Override public void onDiscoveryStopped(String type) { ui.post(timeout); }
    @Override public void onStartDiscoveryFailed(String type, int error) { ui.post(timeout); }
    @Override public void onStopDiscoveryFailed(String type, int error) { ui.post(timeout); }

    // A single resolution at a time is required on older Android releases. Use the one-shot
    // interface for this short search, never retain a resolved address without a pinned ping.
    @SuppressWarnings("deprecation")
    private void next() {
        while (result != null && active == null && !pending.isEmpty()) {
            NsdServiceInfo service = pending.remove();
            active = new Resolver(service.getServiceName());
            try {
                manager.resolveService(service, active);
            } catch (RuntimeException unavailable) {
                active = null;
            }
        }
    }

    private final class Resolver implements NsdManager.ResolveListener {
        private final String name;
        private boolean lost;

        Resolver(String name) { this.name = name; }

        @Override public void onResolveFailed(NsdServiceInfo info, int error) {
            ui.post(() -> resolved(null));
        }

        @Override public void onServiceResolved(NsdServiceInfo info) {
            ui.post(() -> resolved(info));
        }

        @SuppressWarnings("deprecation")
        private void resolved(NsdServiceInfo info) {
            if (active != this || result == null) return;
            active = null;
            if (!lost && info != null) {
                List<InetAddress> hosts = Build.VERSION.SDK_INT >= 34
                        ? info.getHostAddresses() : Collections.singletonList(info.getHost());
                String candidate = DiscoveryEndpoint.candidate(tag, info.getServiceName(),
                        info.getAttributes(), hosts, info.getPort());
                if (candidate != null && !skip.contains(candidate)) {
                    finish(candidate);
                    return;
                }
            }
            next();
        }
    }
}
