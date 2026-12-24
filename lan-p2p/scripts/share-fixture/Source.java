package dev.lanp2p.sharefixture;

import android.app.Activity;
import android.content.ClipData;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Intent;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;

/** A second UID supplies private files using temporary read grants only. */
public final class Source extends Activity {
    private static final String MIME = "application/octet-stream";
    private static final String[] NAMES = {"sample-a.bin", "sample-b.bin"};
    private static final String LARGE = "recording-256MiB.bin";

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (getIntent().getBooleanExtra("large", false)) {
            setTitle(LARGE);
            if (state == null) new Thread(this::prepareLarge).start();
            return;
        }
        setTitle("sample-a.bin  +  sample-b.bin");
        if (state != null) return;
        ArrayList<Uri> items = new ArrayList<>();
        for (int i = 0; i < NAMES.length; i++) {
            byte[] data = new byte[65536 + i];
            Arrays.fill(data, (byte) ('A' + i));
            try (FileOutputStream output = openFileOutput(NAMES[i], MODE_PRIVATE)) {
                output.write(data);
            } catch (IOException error) {
                throw new IllegalStateException(error);
            }
            items.add(Uri.parse("content://" + getPackageName() + "/" + NAMES[i]));
        }
        ClipData clip = ClipData.newRawUri("A", items.get(0));
        clip.addItem(new ClipData.Item(items.get(1)));
        Intent share = new Intent(Intent.ACTION_SEND_MULTIPLE).setType(MIME)
                .setPackage("dev.lanp2p.app").putParcelableArrayListExtra(Intent.EXTRA_STREAM, items)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        share.setClipData(clip);
        startActivity(share);
    }

    private void prepareLarge() {
        byte[] block = new byte[1024 * 1024];
        for (int i = 0; i < block.length; i++) block[i] = (byte) i;
        try (FileOutputStream output = openFileOutput(LARGE, MODE_PRIVATE)) {
            for (int i = 0; i < 256; i++) {
                ByteBuffer.wrap(block).putInt(i);
                output.write(block);
            }
        } catch (IOException error) {
            throw new IllegalStateException(error);
        }
        Uri file = Uri.parse("content://" + getPackageName() + "/" + LARGE);
        Intent share = new Intent(Intent.ACTION_SEND).setPackage("dev.lanp2p.app").setType(MIME)
                .putExtra(Intent.EXTRA_STREAM, file).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        share.setClipData(ClipData.newRawUri(LARGE, file));
        runOnUiThread(() -> startActivity(share));
    }

    public static final class Files extends ContentProvider {
        private File sample(Uri uri) {
            if (("/" + LARGE).equals(uri.getPath())) return new File(getContext().getFilesDir(), LARGE);
            for (String name : NAMES) {
                if (("/" + name).equals(uri.getPath())) return new File(getContext().getFilesDir(), name);
            }
            throw new IllegalArgumentException("Unknown sample");
        }

        @Override public boolean onCreate() { return true; }
        @Override public String getType(Uri uri) { return MIME; }
        @Override public Cursor query(Uri uri, String[] columns, String where, String[] args, String order) {
            File file = sample(uri);
            MatrixCursor row = new MatrixCursor(new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE});
            row.addRow(new Object[]{file.getName(), file.length()});
            return row;
        }
        @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
            if (!mode.equals("r")) throw new FileNotFoundException("Read only");
            return ParcelFileDescriptor.open(sample(uri), ParcelFileDescriptor.MODE_READ_ONLY);
        }
        @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
        @Override public int update(Uri uri, ContentValues values, String where, String[] args) { return 0; }
        @Override public int delete(Uri uri, String where, String[] args) { return 0; }
    }
}
