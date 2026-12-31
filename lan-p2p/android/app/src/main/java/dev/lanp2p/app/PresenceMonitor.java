package dev.lanp2p.app;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;

import org.json.JSONObject;

import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.BiConsumer;

/** Lifecycle and mutable state live on the main thread. Ping never queues behind file I/O. */
final class PresenceMonitor {
    enum State { ONLINE, PENDING, SEARCHING, OFFLINE, EXPIRED, DENIED }
    record Offer(String id, String name, long size, String folder) {}
    private record Probe(State state, Offer offer) {}
    private Offer offer;

    Offer offer() { return offer; }

    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService network;
    private final String peerId;
    private final ExecutorService hintReceiver = Executors.newSingleThreadExecutor();
    private final Runnable endWindow = this::stopHints;
    private final Runnable poll = () -> ping(this.address);
    private final Transfers transfers;
    private final Context app;
    private final BiConsumer<State, String> render;
    private final Runnable onPeerNameChanged;
    private final NsdManager manager;
    private final Map<String, Long> failed = new HashMap<>();
    private ComputerSearch search;
    private AddressHints hints;
    private String queuedHint;
    private int hintProbes;
    private long nextWindow;
    private String address;
    private String tag;
    private long expiry;
    private int generation;
    private boolean inFlight;
    private long retryMs;

    PresenceMonitor(Transfers transfers, NsdManager manager, BiConsumer<State, String> render) {
        this(null, transfers, manager, null, Executors.newSingleThreadExecutor(), render, () -> {});
    }

    PresenceMonitor(Transfers transfers, NsdManager manager, String peerId,
                    ExecutorService network, BiConsumer<State, String> render) {
        this(null, transfers, manager, peerId, network, render, () -> {});
    }

    PresenceMonitor(Context app, Transfers transfers, NsdManager manager, String peerId,
                    ExecutorService network, BiConsumer<State, String> render, Runnable onPeerNameChanged) {
        this.app = app;
        this.transfers = transfers;
        this.manager = manager;
        this.render = render;
        this.peerId = peerId;
        this.network = network;
        this.onPeerNameChanged = onPeerNameChanged;
    }

    void start(String host, long expires, String peerTag) {
        stop();
        address = host;
        tag = peerTag;
        expiry = expires;
        retryMs = 6000;
        ping(host);
    }

    void stop() {
        address = null;
        offer = null;
        generation++;
        ui.removeCallbacks(poll);
        stopHints();
        nextWindow = 0;
        if (search != null) search.close();
        search = null;
        failed.clear();
    }

    void close() {
        stop();
        if (peerId == null) network.shutdown();
        hintReceiver.shutdownNow();
    }

    private void ping(String host) {
        if (address == null || inFlight) return;
        if (System.currentTimeMillis() / 1000 >= expiry) {
            stopHints();
            render.accept(State.EXPIRED, address);
            return;
        }
        inFlight = true;
        int ticket = generation;
        network.execute(() -> {
            Probe result = getStatus(host);
            ui.post(() -> {
                inFlight = false;
                if (address == null) return;
                if (ticket != generation) {
                    // The app resumed or changed computer while the previous ping was in flight.
                    ping(address);
                    return;
                }
                State hint = result.state();
                offer = result.offer();
                if (hint == State.OFFLINE) {
                    if (!host.equals(address)) {
                        failed.put(host, SystemClock.elapsedRealtime() + 30000);
                    }
                    if (queuedHint != null && tryHint()) return;
                    if (host.equals(address) && tag.matches("[0-9a-f]{16}")) {
                        startHints();
                        if (manager != null) discover();
                        else retry();
                    } else {
                        retry();
                    }
                    return;
                }
                stopHints();
                nextWindow = 0;
                if (hint == State.DENIED || hint == State.EXPIRED) {
                    render.accept(hint, address);
                    return;
                }
                // Rust confirmed the pinned certificate, authorization and heartbeat response.
                address = host;
                failed.clear();
                retryMs = 6000;
                render.accept(hint, address);
                ui.postDelayed(poll, 6000);
            });
        });
    }

    private void startHints() {
        long now = SystemClock.elapsedRealtime();
        long remaining = expiry * 1000 - System.currentTimeMillis();
        if (hints != null || now < nextWindow || remaining <= 0) return;
        long window = Math.min(90000, remaining);
        nextWindow = now + window + 30000;
        AddressHints listener = new AddressHints(tag);
        hints = listener;
        hintProbes = 0;
        ui.postDelayed(endWindow, window);
        hintReceiver.execute(() -> listener.listen(host -> ui.post(() -> {
            if (hints != listener || host.equals(address)) return;
            // A hint might arrive during a cached-address timeout. Keep at most one.
            queuedHint = host;
            if (!inFlight) tryHint();
        })));
    }

    private boolean tryHint() {
        String host = queuedHint;
        queuedHint = null;
        if (hintProbes >= 6 || SystemClock.elapsedRealtime() < failed.getOrDefault(host, 0L)) {
            return false;
        }
        hintProbes++;
        ui.removeCallbacks(poll);
        if (search != null) search.close();
        search = null;
        // A hint cannot update the route. The regular pinned mTLS heartbeat must succeed.
        ping(host);
        return true;
    }

    private void stopHints() {
        ui.removeCallbacks(endWindow);
        queuedHint = null;
        if (hints != null) hints.close();
        hints = null;
    }

    private void discover() {
        render.accept(State.SEARCHING, address);
        long now = SystemClock.elapsedRealtime();
        failed.values().removeIf(until -> until <= now);
        Set<String> skip = new HashSet<>(failed.keySet());
        skip.add(address);
        search = new ComputerSearch(ui, manager, tag, skip);
        search.start(candidate -> {
            search = null;
            if (candidate == null) retry();
            else ping(candidate);
        });
    }

    private void retry() {
        render.accept(State.OFFLINE, address);
        ui.postDelayed(poll, retryMs);
        retryMs = Math.min(30000, retryMs * 2);
    }

    private Probe getStatus(String host) {
        try {
            JSONObject request = new JSONObject().put("op", "ping").put("address", host);
            if (peerId != null) request.put("peerId", peerId);
            if (app != null) request.put("name", LocalDeviceName.current(app));
            JSONObject result = transfers.call(request);
            if (result.has("peerName") && onPeerNameChanged != null) {
                ui.post(onPeerNameChanged);
            }
            JSONObject meta = result.optJSONObject("offer");
            String rawFolder = meta == null ? "" : meta.optString("folder", "").trim();
            Offer pending = meta == null ? null :
                    new Offer(meta.getString("id"), meta.getString("name"), meta.getLong("size"),
                            rawFolder.isEmpty() ? null : rawFolder);
            State state = switch (result.getString("state")) {
                case "expired" -> State.EXPIRED;
                case "denied" -> State.DENIED;
                case "online" -> pending != null || result.optBoolean("pending") ? State.PENDING : State.ONLINE;
                default -> State.OFFLINE;
            };
            return new Probe(state, state == State.PENDING ? pending : null);
        } catch (Exception ignored) {
            // A sleeping desktop is common. Do not replace the user's latest transfer result.
            return new Probe(State.OFFLINE, null);
        }
    }
}
