package dev.lanp2p.app;

/** One foreground task at a time. Native calls, including callbacks, run off the UI thread. */
public final class NativeBridge {
    static {
        System.loadLibrary("lanp2p");
    }

    public interface Progress {
        void update(long done, long total);
    }

    private final Progress progress;

    public NativeBridge(Progress progress) {
        this.progress = progress;
    }

    public native String call(String stateDir, String requestJson, int fd);

    public void onProgress(long done, long total) {
        progress.update(done, total);
    }
}
