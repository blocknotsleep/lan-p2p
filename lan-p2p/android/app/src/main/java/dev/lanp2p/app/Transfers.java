package dev.lanp2p.app;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.os.ParcelFileDescriptor;
import android.provider.MediaStore;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import android.webkit.MimeTypeMap;

import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.Locale;

/** Android content provider access. Rust handles network I/O and integrity verification. */
final class Transfers {
    record Item(Uri uri, String name, long size) {}
    record Published(Uri uri, String name) {}

    private final ContentResolver resolver;
    private final NativeBridge bridge;
    private final File cache;
    private final File incoming;
    private final String state;

    Transfers(Context app, NativeBridge.Progress progress) {
        resolver = app.getContentResolver();
        cache = app.getCacheDir();
        incoming = new File(app.getNoBackupFilesDir(), "incoming");
        state = new File(app.getNoBackupFilesDir(), "p2p").getAbsolutePath();
        bridge = new NativeBridge(progress);
    }

    JSONObject call(JSONObject request) throws Exception {
        return call(request, null);
    }

    private JSONObject call(JSONObject request, ParcelFileDescriptor pfd) throws Exception {
        JSONObject result = new JSONObject(bridge.call(state, request.toString(),
                pfd == null ? -1 : pfd.detachFd()));
        if (!result.getBoolean("ok")) {
            throw new IOException(result.optString("error", "传输失败，请重试"));
        }
        return result;
    }

    Item inspect(Uri uri) throws IOException {
        if (uri == null || !ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())
                || uri.getAuthority() == null || uri.getAuthority().isEmpty()) {
            throw new IOException("无法读取此文件，请点「选择文件」重新选择");
        }
        String type = resolver.getType(uri);
        if (DocumentsContract.Document.MIME_TYPE_DIR.equals(type)
                || (type != null && type.startsWith("vnd.android.cursor.dir/"))) {
            throw new IOException("请选择单个文件，暂不支持文件夹");
        }
        String name = null;
        long size = -1;
        try (Cursor cursor = resolver.query(uri,
                new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE},
                null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int title = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                int length = cursor.getColumnIndex(OpenableColumns.SIZE);
                if (title >= 0 && !cursor.isNull(title)) name = cursor.getString(title);
                if (length >= 0 && !cursor.isNull(length)) size = cursor.getLong(length);
            }
        }
        if (name == null || name.trim().isEmpty()) {
            String extension = type == null ? null : MimeTypeMap.getSingleton().getExtensionFromMimeType(type);
            name = extension == null ? "file" : "file." + extension;
        }
        return new Item(uri, name, size < 0 ? -1 : size);
    }

    JSONObject send(String peerId, String address, Item item, String job) throws Exception {
        return send(peerId, address, item, null, job);
    }

    JSONObject send(String peerId, String address, Item item, String customName, String job) throws Exception {
        return send(peerId, address, item, customName, null, job);
    }

    JSONObject send(String peerId, String address, Item item, String customName, String folder, String job) throws Exception {
        if (peerId == null || !peerId.matches("[a-f0-9]{64}")) {
            throw new IOException("请重新选择接收设备");
        }
        String finalName = (customName != null && !customName.trim().isEmpty()) ? customName.trim() : item.name();
        // Most providers return a regular file. Only spool pipes with no known size.
        try (ParcelFileDescriptor pfd = resolver.openFileDescriptor(item.uri(), "r")) {
            if (pfd == null) throw new IOException("文件不可读，请重新选择");
            long size = pfd.getStatSize();
            if (size < 0) size = item.size();
            if (size >= 0) return sendFd(peerId, address, finalName, folder, size, pfd, job);

            File tmp = File.createTempFile("outgoing-", ".part", cache);
            try {
                try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(pfd)) {
                    Files.copy(in, tmp.toPath(), StandardCopyOption.REPLACE_EXISTING);
                }
                try (ParcelFileDescriptor exact = ParcelFileDescriptor.open(tmp,
                        ParcelFileDescriptor.MODE_READ_ONLY)) {
                    return sendFd(peerId, address, finalName, folder, tmp.length(), exact, job);
                }
            } finally {
                tmp.delete();
            }
        }
    }

    JSONObject sendLocalFile(String peerId, String address, File file, String customName, String job) throws Exception {
        if (peerId == null || !peerId.matches("[a-f0-9]{64}")) {
            throw new IOException("请重新选择接收设备");
        }
        if (file == null || !file.isFile()) {
            throw new IOException("文件不存在或已移除");
        }
        String finalName = (customName != null && !customName.trim().isEmpty()) ? customName.trim() : file.getName();
        try (ParcelFileDescriptor pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)) {
            return sendFd(peerId, address, finalName, null, file.length(), pfd, job);
        }
    }

    private JSONObject sendFd(String peerId, String address, String name, String folder, long size,
                              ParcelFileDescriptor pfd, String job)
            throws Exception {
        JSONObject request = new JSONObject().put("op", "send").put("address", address).put("job", job)
                .put("peerId", peerId).put("name", name).put("size", size);
        if (folder != null && !folder.trim().isEmpty()) {
            request.put("folder", folder.trim());
        }
        // This transfers ownership to Rust. No Java reads or closes on the detached FD.
        return call(request, pfd);
    }

    File pending() {
        // Committed downloads survive an interrupted export. Rust temp files are hidden.
        File[] files = incoming.listFiles(file -> file.isFile() && !file.isHidden());
        return files != null && files.length > 0 ? files[0] : null;
    }

    File receive(String peerId, String address, String offerId, String job) throws Exception {
        return receiveTo(peerId, address, offerId, job, incoming);
    }

    File receiveTo(String peerId, String address, String offerId, String job, File targetDir) throws Exception {
        Files.createDirectories(targetDir.toPath());
        JSONObject res = call(new JSONObject().put("op", "receive").put("address", address)
                .put("peerId", peerId).put("offerId", offerId).put("job", job).put("dir", targetDir.getAbsolutePath()));
        File received = new File(res.getString("path")).getCanonicalFile();
        if (!targetDir.getCanonicalFile().equals(received.getParentFile()) || !received.isFile()) {
            throw new IOException("接收文件路径无效");
        }
        return received;
    }

    static String mime(File file) {
        String name = file.getName();
        String ext = name.substring(name.lastIndexOf('.') + 1).toLowerCase(Locale.ROOT);
        String mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext);
        return mime != null ? mime : "application/octet-stream";
    }

    // A completed download becomes visible to other apps only after a successful copy.
    Published publish(File source) throws IOException {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw new IOException("请使用「另存到…」选择文件保存位置");
        }
        ContentValues values = new ContentValues();
        values.put(MediaStore.MediaColumns.DISPLAY_NAME, source.getName());
        values.put(MediaStore.MediaColumns.MIME_TYPE, mime(source));
        values.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/LAN P2P");
        values.put(MediaStore.MediaColumns.IS_PENDING, 1);
        Uri uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
        if (uri == null) throw new IOException("无法写入下载目录");
        try {
            export(source, uri);
            values.clear();
            values.put(MediaStore.MediaColumns.IS_PENDING, 0);
            if (resolver.update(uri, values, null, null) != 1) throw new IOException("无法保存文件");
        } catch (Exception error) {
            resolver.delete(uri, null, null);
            throw error;
        }
        try {
            return new Published(uri, inspect(uri).name());
        } catch (IOException | RuntimeException ignored) {
            return new Published(uri, source.getName());
        }
    }

    void export(File file, Uri uri) throws IOException {
        if (uri == null || !ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())) {
            throw new IOException("请选择有效的保存位置");
        }
        try (OutputStream out = resolver.openOutputStream(uri, "w")) {
            if (out == null) throw new IOException("无法保存文件");
            if (Files.copy(file.toPath(), out) != file.length()) throw new IOException("文件保存不完整");
        }
    }
}
