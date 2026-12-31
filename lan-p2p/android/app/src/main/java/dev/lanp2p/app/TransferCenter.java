package dev.lanp2p.app;

import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.net.nsd.NsdManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.text.format.Formatter;
import android.widget.Toast;

import org.json.JSONObject;

import java.io.File;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import dev.lanp2p.app.PairedDevices.Peer;
import dev.lanp2p.app.PresenceMonitor.Offer;

/** Main-looper owner of the authenticated pollers, receive queue and notification actions.
 * Activity/Service transitions change observers, never create a second consumer of an offer.
 */
final class TransferCenter {
    static TransferCenter get(Context context) {
        return ((TransferApplication) context.getApplicationContext()).center();
    }

    enum Phase { REQUEST, QUEUED, DECLINING, RECEIVING, SENDING, WAITING, CANCELLING, SAVING }

    static final class Task {
        final String id, peerId, peer, name;
        final Offer offer; // null for outbound
        Phase phase;
        long done, size, started, lastNotice;
        boolean notified;

        Task(String id, String peerId, String peer, String name, long size, Offer offer, Phase phase) {
            this.id = id;
            this.peerId = peerId;
            this.peer = peer;
            this.name = name;
            this.size = size;
            this.offer = offer;
            this.phase = phase;
        }

        String sequence = "";
        String subfolder = null;
        int batchIndex = 0;
        int batchCount = 1;
        long batchDoneOffset = 0;
        long batchTotalBytes = -1;
        long batchStarted = 0;

        int permille() {
            if (batchCount > 1) {
                if (batchTotalBytes > 0) {
                    return (int) Math.min(1000, (batchDoneOffset + Math.max(0, done)) * 1000.0 / batchTotalBytes);
                }
                int filePermille = size == 0 ? 1000 : (size < 0 ? 0 : (int) Math.min(1000, done * 1000.0 / size));
                return (int) Math.min(1000, (batchIndex * 1000L + filePermille) / batchCount);
            }
            return size == 0 ? 1000 : (int) Math.min(1000, done * 1000.0 / size);
        }
        boolean indeterminate() {
            if (batchCount > 1 && batchIndex > 0) return false;
            return phase != Phase.SENDING && phase != Phase.RECEIVING || size < 0;
        }
        boolean cancellable() {
            return phase == Phase.QUEUED || phase == Phase.RECEIVING || phase == Phase.SENDING || phase == Phase.WAITING;
        }

        String title() {
            return switch (phase) {
                case REQUEST -> "待接受 · " + peer;
                case QUEUED -> "排队中 · " + peer;
                case DECLINING -> "正在拒绝 · " + peer;
                case RECEIVING -> "正在接收 · " + peer;
                case SENDING -> batchCount > 1
                        ? "正在发送 · " + peer + " (" + (batchIndex + 1) + "/" + batchCount + ")"
                        : sequence + "正在发送 · " + peer;
                case WAITING -> batchCount > 1
                        ? "等待 " + peer + " 接受 (" + (batchIndex + 1) + "/" + batchCount + ")"
                        : sequence + "等待 " + peer + " 接受";
                case CANCELLING -> "正在取消";
                case SAVING -> "正在保存到下载目录";
            };
        }

        String detail(Context app) {
            if (!indeterminate() && batchCount > 1 && batchTotalBytes > 0) {
                long overallDone = Math.min(batchTotalBytes, batchDoneOffset + Math.max(0, done));
                long startRef = batchStarted > 0 ? batchStarted : started;
                long ms = Math.max(1, SystemClock.elapsedRealtime() - startRef);
                String speed = Formatter.formatShortFileSize(app, (long) (overallDone * 1000.0 / ms));
                return String.format(Locale.getDefault(), "%.1f%%   %s / %s   %s/s", permille() / 10.0,
                        Formatter.formatShortFileSize(app, overallDone),
                        Formatter.formatShortFileSize(app, batchTotalBytes), speed);
            }
            String total = size < 0 ? "大小未知" : Formatter.formatShortFileSize(app, size);
            if (indeterminate()) return total;
            long ms = Math.max(1, SystemClock.elapsedRealtime() - started);
            String speed = Formatter.formatShortFileSize(app, (long) (done * 1000.0 / ms));
            return String.format(Locale.getDefault(), "%.1f%%   %s / %s   %s/s", permille() / 10.0,
                    Formatter.formatShortFileSize(app, done), total, speed);
        }
    }

    private static final int MAX_ACTIVE = 2;
    private final Context app;
    final TransferNotices notices;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService poll = Executors.newFixedThreadPool(4);
    private final ExecutorService files = Executors.newFixedThreadPool(MAX_ACTIVE);
    private final ExecutorService control = Executors.newSingleThreadExecutor();
    private final Transfers transfers;
    private final Map<String, Watch> watches = new LinkedHashMap<>();
    private final Map<String, Task> jobs = new LinkedHashMap<>();
    private final Map<String, String> consumed = new HashMap<>();
    record UploadResult(Task task, boolean delivered, String title, String detail) {}
    private UploadResult pendingResult;

    interface DeviceListener {
        void presence(String id, PresenceMonitor.State state, String address, Offer offer);
        void tasksChanged();
        default void peerNameChanged() {}
    }
    interface Listener extends DeviceListener {
        void uploadFinished(UploadResult result);
        void receipt(Task task, Transfers.Published file, String title, String detail);
    }

    private Listener activity;
    private DeviceListener popup;
    private boolean listening, background;
    private int receiving;
    private Task outgoing;
    private SharedUpload shared;

    /** One foreground service holds the URI grants for this entire selection. */
    private static final class SharedUpload {
        final String address;
        final String folder;
        final List<Transfers.Item> items;
        final long totalBytes;
        long completedBytes;
        long started;
        int index;
        boolean running;

        SharedUpload(String address, String folder, List<Transfers.Item> items) {
            this.address = address;
            this.folder = folder;
            this.items = new ArrayList<>(items);
            long sum = 0;
            boolean known = true;
            for (Transfers.Item item : items) {
                if (item.size() < 0) { known = false; break; }
                sum += item.size();
            }
            this.totalBytes = known ? sum : -1;
        }
    }

    TransferCenter(Context context) {
        app = context;
        notices = new TransferNotices(app);
        transfers = new Transfers(app, (a,b) -> {});
    }

    private final class Watch {
        final String id, label, tag;
        final long expiry;
        final boolean automatic;
        String address;
        final PresenceMonitor monitor;
        PresenceMonitor.State state = PresenceMonitor.State.SEARCHING;
        Offer offer;

        Watch(Peer p, String displayName) {
            id = p.id;
            label = displayName;
            tag = p.tag;
            expiry = p.expires;
            address = p.address;
            automatic = p.autoAccept;
            monitor = new PresenceMonitor(app, transfers, app.getSystemService(NsdManager.class),
                    id, poll, this::event, () -> {
                        if (activity != null) activity.peerNameChanged();
                    });
        }

        void start() {
            if (state != PresenceMonitor.State.ONLINE && state != PresenceMonitor.State.PENDING) {
                state = PresenceMonitor.State.SEARCHING;
                offer = null;
            }
            monitor.start(address, expiry, tag);
        }

        private void event(PresenceMonitor.State status, String endpoint) {
            if (!listening || watches.get(id) != this) return;
            state = status;
            offer = monitor.offer();
            if (state == PresenceMonitor.State.ONLINE || state == PresenceMonitor.State.PENDING) address = endpoint;
            if (activity != null) activity.presence(id, state, address, offer);
            if (popup != null) popup.presence(id, state, address, offer);
            // A share sheet alone must not opt the phone into receiving files.
            if (activity != null || background) updateOffer(this);
        }
    }

    void reload(PairedDevices grid, Map<String, Peer> peers) {
        // Keep queued work when returning from a notification or editing an unrelated
        // device. A changed grant or disconnected peer must approve a fresh request.
        for (Watch watch : new ArrayList<>(watches.values())) {
            Peer peer = peers.get(watch.id);
            if (peer != null && peer.expires == watch.expiry && peer.autoAccept == watch.automatic
                    && peer.address.equals(watch.address) && watch.label.equals(grid.label(peer))) continue;
            watch.monitor.close();
            watches.remove(watch.id);
            for (Task task : tasks()) {
                if (watch.id.equals(task.peerId) && (task.phase == Phase.REQUEST || task.phase == Phase.QUEUED)) {
                    discard(task);
                }
            }
        }
        for (Peer peer : peers.values()) {
            Watch previous = watches.get(peer.id);
            if (previous != null) {
                grid.updatePresence(previous.id, previous.state, previous.address, previous.offer);
                continue;
            }
            Watch watch = new Watch(peer, grid.label(peer));
            watches.put(peer.id, watch);
            if (listening) watch.start();
        }
        if (watches.isEmpty()) disableBackground();
        changed();
    }

    void attach(Listener listener) {
        activity = listener;
        if (pendingResult != null) {
            UploadResult result = pendingResult;
            pendingResult = null;
            listener.uploadFinished(result);
        }
        syncWatchers();
        for (Watch watch : watches.values()) listener.presence(watch.id, watch.state, watch.address, watch.offer);
        changed();
    }

    void attachPopup(DeviceListener listener) {
        popup = listener;
        syncWatchers();
        for (Watch watch : watches.values()) listener.presence(watch.id, watch.state, watch.address, watch.offer);
        listener.tasksChanged();
    }

    void detach(DeviceListener listener) {
        if (popup == listener) popup = null;
        if (activity == listener) activity = null;
        syncWatchers();
    }

    void setAddress(String id, String address) {
        Watch watch = watches.get(id);
        if (watch == null) return;
        watch.address = address;
        if (listening) watch.start();
    }

    boolean background() { return background; }

    void enableBackground() {
        if (background || !notices.canAsk()) return;
        if (watches.isEmpty()) {
            Toast.makeText(app, "请先配对一台电脑", Toast.LENGTH_SHORT).show();
            return;
        }
        try {
            app.startForegroundService(new Intent(app, ReceiveService.class));
        } catch (RuntimeException e) {
            Toast.makeText(app, "系统不允许启动后台接收，请在前台重试", Toast.LENGTH_LONG).show();
        }
    }

    void serviceRunning(boolean running) {
        background = running;
        syncWatchers();
        changed();
    }

    void disableBackground() {
        if (background) {
            serviceRunning(false);
            app.stopService(new Intent(app, ReceiveService.class));
        }
    }

    private void syncWatchers() {
        boolean next = activity != null || background || popup != null;
        if (next != listening) {
            listening = next;
            for (Watch watch : watches.values()) {
                if (next) watch.start();
                else watch.monitor.stop();
            }
        }
        if (activity == null && !background) {
            for (Task task : tasks()) {
                if (task.phase == Phase.REQUEST || task.phase == Phase.QUEUED) discard(task);
            }
        }
    }

    private void updateOffer(Watch watch) {
        Offer offer = watch.offer;
        for (Task existing : tasks()) {
            if (existing.offer == null || !existing.peerId.equals(watch.id)) continue;
            if (existing.offer.equals(offer)) return;
            if (existing.phase == Phase.REQUEST || existing.phase == Phase.QUEUED) discard(existing);
        }
        if (offer != null && !offer.id().equals(consumed.get(watch.id))) {
            Task task = new Task(UUID.randomUUID().toString(), watch.id, watch.label, offer.name(), offer.size(),
                    offer, watch.automatic ? Phase.QUEUED : Phase.REQUEST);
            task.subfolder = offer.folder();
            jobs.put(task.id, task);
            if (watch.automatic) {
                notices.progress(task);
                drain();
            } else task.notified = notices.request(task);
        }
        changed();
    }

    List<Task> tasks() { return new ArrayList<>(jobs.values()); }
    Task find(String id) { return jobs.get(id); }
    int count() { return jobs.size(); }

    private void changed() {
        if (activity != null) activity.tasksChanged();
        if (popup != null) popup.tasksChanged();
    }

    private void discard(Task task) {
        jobs.remove(task.id);
        notices.clear(task.id);
    }

    void act(String id, String action) {
        act(id, action, null);
    }

    void act(String id, String action, String subfolder) {
        if (TransferNotices.STOP.equals(action)) {
            disableBackground();
            return;
        }
        Task task = jobs.get(id);
        if (task == null) return;
        if (TransferNotices.CANCEL.equals(action)) {
            if (!task.cancellable()) return;
            if (task.phase == Phase.QUEUED) {
                reject(task);
                return;
            }
            task.phase = Phase.CANCELLING;
            notices.progress(task);
            changed();
            control.execute(() -> {
                try { transfers.call(new JSONObject().put("op","abort").put("job", id)); }
                catch (Exception ignored) { /* The original transfer reports success or failure. */ }
            });
            return;
        }
        if (task.phase != Phase.REQUEST) return;
        if (TransferNotices.ACCEPT.equals(action)) {
            if (subfolder != null && !subfolder.trim().isEmpty()) {
                task.subfolder = subfolder.trim();
            }
            task.phase = Phase.QUEUED;
            notices.clear(id);
            notices.progress(task);
            drain();
        } else if (TransferNotices.DECLINE.equals(action)) {
            reject(task);
        }
        changed();
    }

    private void reject(Task task) {
        Watch watch = watches.get(task.peerId);
        if (watch == null || !task.offer.equals(watch.offer)) { discard(task); changed(); return; }
        task.phase = Phase.DECLINING;
        notices.clear(task.id);
        consumed.put(task.peerId, task.offer.id());
        changed();
        String address = watch.address;
        control.execute(() -> {
            try {
                transfers.call(new JSONObject().put("op", "decline").put("peerId", task.peerId)
                        .put("address", address).put("offerId", task.offer.id()));
                ui.post(() -> finish(task, null, "已拒绝", task.name, false));
            } catch (Exception e) {
                ui.post(() -> finish(task, null, "请求已失效", task.name, false));
            }
        });
    }

    private void drain() {
        for (Task task : tasks()) {
            if (receiving >= MAX_ACTIVE) return;
            if (task.phase != Phase.QUEUED) continue;
            Watch source = watches.get(task.peerId);
            if (source == null || !task.offer.equals(source.offer)
                    || source.expiry <= System.currentTimeMillis()/1000) {
                discard(task);
                continue;
            }
            task.phase = Phase.RECEIVING;
            task.started = SystemClock.elapsedRealtime();
            consumed.put(task.peerId, task.offer.id());
            receiving++;
            notices.progress(task);
            String address = source.address;
            files.execute(() -> receive(task, address));
        }
    }

    private void receive(Task task, String address) {
        Transfers worker = new Transfers(app, (done,total) -> ui.post(() -> progress(task.id, done, total)));
        try {
            File targetDir = FileVault.targetDir(app, task.subfolder);
            File file = worker.receiveTo(task.peerId, address, task.offer.id(), task.id, targetDir);
            ui.post(() -> {
                task.phase = Phase.SAVING;
                notices.progress(task);
                changed();
            });
            FileVault.recordReceived(app, file, task.peer);
            android.net.Uri providerUri = FileVault.contentUri(app, file);
            Transfers.Published saved = new Transfers.Published(providerUri, file.getName());
            String loc = task.subfolder != null && !task.subfolder.isEmpty()
                    ? FileVault.today() + "/" + task.subfolder
                    : FileVault.today();
            ui.post(() -> {
                RecentTransfers.persist(app, saved.name(), task.peer, saved.uri());
                finish(task, saved, "已保存到文件库", saved.name() + " · " + loc, true);
            });
        } catch (Exception e) {
            ui.post(() -> finish(task, null, task.phase == Phase.CANCELLING ? "传输已取消" : "接收未完成",
                    task.name, true));
        }
    }

    // Upload ownership stays here when the caller leaves the share sheet or Activity.
    void upload(String id, Peer peer, String title, Transfers.Item file) {
        upload(id, peer, title, file, null);
    }

    void upload(String id, Peer peer, String title, Transfers.Item file, String customName) {
        if (outgoing != null) throw new IllegalStateException("已有正在发送的任务");
        String display = (customName != null && !customName.trim().isEmpty()) ? customName.trim() : file.name();
        Transfers.Item effective = new Transfers.Item(file.uri(), display, file.size());
        sending(id, peer, title, effective);
        dispatch(outgoing, peer.address, file, customName);
    }

    void uploadLocal(String id, Peer peer, String title, File file, String customName) {
        if (outgoing != null) throw new IllegalStateException("已有正在发送的任务");
        String display = (customName != null && !customName.trim().isEmpty()) ? customName.trim() : file.getName();
        Transfers.Item meta = new Transfers.Item(FileVault.contentUri(app, file), display, file.length());
        sending(id, peer, title, meta);
        dispatchLocal(outgoing, peer.address, file, customName);
    }

    private void dispatchLocal(Task task, String address, File file, String customName) {
        String id = task.id;
        files.execute(() -> {
            Transfers worker = new Transfers(app, (done, total) -> ui.post(() -> progress(id, done, total)));
            try {
                String name = worker.sendLocalFile(task.peerId, address, file, customName, id).optString("name", task.name);
                ui.post(() -> sent(new UploadResult(task, true, "发送完成", "已送达 " + task.peer + " · " + name)));
            } catch (Exception error) {
                ui.post(() -> {
                    String message = task.phase == Phase.CANCELLING ? "传输已取消" : "发送未完成";
                    String detail = error.getMessage();
                    if (detail == null) detail = "请检查电脑连接后重试";
                    sent(new UploadResult(task, false, message, detail));
                });
            }
        });
    }

    boolean startShare(Peer peer, String title, List<Transfers.Item> items) {
        return startShare(peer, title, items, null);
    }

    boolean startShare(Peer peer, String title, List<Transfers.Item> items, String folder) {
        if (outgoing != null || items.isEmpty() || peer.expired() || !peer.online()) return false;
        // Forward only the confirmed content URIs. The original Activity grant
        // may disappear as soon as finish() returns to the source application.
        ClipData clip = ClipData.newRawUri("局域互传", items.get(0).uri());
        for (int i = 1; i < items.size(); i++) clip.addItem(new ClipData.Item(items.get(i).uri()));
        String cleanFolder = (folder != null && !folder.trim().isEmpty()) ? folder.trim() : null;
        shared = new SharedUpload(peer.address, cleanFolder, items);
        Task first = nextTask(peer.id, title);
        Intent start = new Intent(app, SendService.class).putExtra("job", first.id)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        start.setClipData(clip);
        try {
            if (app.startForegroundService(start) == null) throw new IllegalStateException();
        } catch (RuntimeException denied) {
            jobs.remove(first.id);
            outgoing = null;
            shared = null;
            return false;
        }
        changed();
        return true;
    }

    private Task nextTask(String peerId, String title) {
        Transfers.Item item = shared.items.get(shared.index);
        boolean continuingBatch = shared.items.size() > 1 && shared.index > 0;
        Phase initialPhase = continuingBatch ? Phase.SENDING : Phase.WAITING;
        Task task = new Task(UUID.randomUUID().toString(), peerId, title, item.name(), item.size(), null, initialPhase);
        task.batchIndex = shared.index;
        task.batchCount = shared.items.size();
        task.batchDoneOffset = shared.completedBytes;
        task.batchTotalBytes = shared.totalBytes;
        task.batchStarted = shared.started;
        if (continuingBatch) {
            task.started = shared.started > 0 ? shared.started : SystemClock.elapsedRealtime();
        }
        if (shared.items.size() > 1) task.sequence = (shared.index + 1) + "/" + shared.items.size() + " · ";
        jobs.put(task.id, task);
        outgoing = task;
        return task;
    }

    void shareServiceReady(Task task) {
        if (shared == null || shared.running || task != outgoing) return;
        if (task.phase == Phase.CANCELLING) {
            sent(new UploadResult(task, false, "传输已取消", task.name));
            return;
        }
        shared.running = true;
        dispatch(task, shared.address, shared.items.get(shared.index), null, shared.folder);
    }

    boolean shareServiceUnavailable(Task task) {
        if (shared == null || task != outgoing) return false;
        sent(new UploadResult(task, false, "无法后台发送", "请从应用内选择设备后重试"));
        return true;
    }

    private void dispatch(Task task, String address, Transfers.Item file, String customName) {
        dispatch(task, address, file, customName, null);
    }

    private void dispatch(Task task, String address, Transfers.Item file, String customName, String folder) {
        String id = task.id;
        files.execute(() -> {
            Transfers worker = new Transfers(app, (done,total) -> ui.post(() -> progress(id, done, total)));
            try {
                String name = worker.send(task.peerId, address, file, customName, folder, id).optString("name", file.name());
                ui.post(() -> sent(new UploadResult(task, true, "发送完成", "已送达 " + task.peer + " · " + name)));
            } catch (Exception error) {
                ui.post(() -> {
                    String message = task.phase == Phase.CANCELLING ? "传输已取消" : "发送未完成";
                    String detail = error instanceof SecurityException || error instanceof java.io.FileNotFoundException
                            ? app.getString(R.string.file_access_failed) : error.getMessage();
                    if (detail == null) detail = "请检查电脑连接后重试";
                    sent(new UploadResult(task, false, message, detail));
                });
            }
        });
    }

    private void sending(String id, Peer peer, String title, Transfers.Item file) {
        Task task = new Task(id, peer.id, title, file.name(), file.size(), null, Phase.WAITING);
        jobs.put(id, task);
        outgoing = task;
        try {
            app.startForegroundService(new Intent(app, SendService.class).putExtra("job", id));
        } catch (RuntimeException unavailable) {
            // FGS restrictions must never prevent an otherwise valid foreground send.
            notices.progress(task);
            Toast.makeText(app, "请保持应用在前台，直至发送完成", Toast.LENGTH_LONG).show();
        }
        changed();
    }

    Task outgoing() { return outgoing; }

    void progress(String id, long done, long total) {
        Task task = jobs.get(id);
        if (task == null || task.phase == Phase.CANCELLING) return;
        long now = SystemClock.elapsedRealtime();
        if (task.phase == Phase.WAITING) {
            task.phase = Phase.SENDING;
            task.started = now;
        }
        if (shared != null && task == outgoing && shared.started == 0) {
            shared.started = now;
            task.batchStarted = now;
        }
        task.done = done;
        task.size = total;
        boolean transientSmall = task.batchCount == 1 && total >= 0 && total < 5L * 1024 * 1024 && (now - task.started) < 400L;
        if (!transientSmall && (now - task.lastNotice >= 1000 || done == total)) {
            notices.progress(task);
            task.lastNotice = now;
        }
        changed();
    }

    private void sent(UploadResult result) {
        Task task = result.task();
        if (task != outgoing) return;
        jobs.remove(task.id);
        if (result.delivered()) RecentTransfers.persist(app,task.name,task.peer,null);
        SharedUpload batch = shared;
        if (batch != null && result.delivered()) {
            batch.completedBytes += Math.max(0, task.size);
        }
        if (batch != null && result.delivered() && ++batch.index < batch.items.size()
                && task.phase != Phase.CANCELLING) {
            Task next = nextTask(task.peerId, task.peer);
            notices.progress(next);
            changed();
            dispatch(next, batch.address, batch.items.get(batch.index), null, batch.folder);
            return;
        }
        outgoing = null;
        shared = null;
        app.stopService(new Intent(app, SendService.class));
        notices.sent();
        changed();
        if (batch != null) {
            String title = result.title();
            String detail = result.detail();
            if (batch.items.size() > 1) {
                boolean complete = batch.index == batch.items.size();
                if (!complete && task.phase == Phase.CANCELLING) title = "传输已取消";
                detail = "已送达 " + task.peer + " · " + batch.index + "/" + batch.items.size() + " 个文件"
                        + (result.delivered() ? "" : "\n" + result.detail());
            }
            if (activity != null) activity.uploadFinished(new UploadResult(task, result.delivered(), title, detail));
            if (notices.allowed()) notices.finished(task, null, title, detail);
            else Toast.makeText(app, title + " · " + task.peer, Toast.LENGTH_SHORT).show();
            return;
        }
        if (activity != null) activity.uploadFinished(result);
        else {
            // The original picker may be resumed after the foreground service has stopped.
            pendingResult = result;
            notices.finished(task, null, result.title(), result.detail());
        }
    }

    private void finish(Task task, Transfers.Published file, String title, String detail, boolean notify) {
        boolean wasActive = task.phase != Phase.DECLINING;
        if (wasActive) receiving--;
        discard(task);
        if (notify) notices.finished(task,file,title,detail);
        if (activity != null) activity.receipt(task,file,title,detail);
        drain();
        changed();
    }
}
