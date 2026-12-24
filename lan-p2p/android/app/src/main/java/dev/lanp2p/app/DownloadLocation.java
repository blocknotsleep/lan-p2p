package dev.lanp2p.app;

import android.app.Activity;
import android.app.DownloadManager;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Bundle;
import android.provider.DocumentsContract;

/** Notification target, not exported. Prefer the system file manager over opening a received file. */
public final class DownloadLocation extends Activity {
    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        Uri folder = DocumentsContract.buildDocumentUri("com.android.externalstorage.documents",
                "primary:Download/LAN P2P");
        Intent view = new Intent(Intent.ACTION_VIEW).setDataAndType(folder,
                DocumentsContract.Document.MIME_TYPE_DIR);
        if (!openSystemFolder(view) && !launch(new Intent(DownloadManager.ACTION_VIEW_DOWNLOADS))) {
            // Some OEMs lack a Downloads activity. Ask the user which viewer to use.
            Intent open = new Intent(Intent.ACTION_VIEW).setDataAndType(getIntent().getData(), getIntent().getType())
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            Intent chooser = Intent.createChooser(open, "打开已接收文件");
            chooser.putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, new android.content.ComponentName[] {
                    new android.content.ComponentName(this, MainActivity.class)});
            if (!launch(chooser)) launch(new Intent(this, MainActivity.class));
        }
        finish();
    }

    private boolean openSystemFolder(Intent view) {
        // Our wildcard VIEW filter must not handle a folder. Do not grant directory
        // access: only explicitly target a file manager already trusted by the OS.
        PackageManager manager = getPackageManager();
        int flags = PackageManager.MATCH_DEFAULT_ONLY | PackageManager.MATCH_SYSTEM_ONLY;
        for (ResolveInfo candidate : manager.queryIntentActivities(view, flags)) {
            ActivityInfo activity = candidate.activityInfo;
            if (activity == null || !activity.exported || getPackageName().equals(activity.packageName)
                    || manager.checkPermission("android.permission.MANAGE_DOCUMENTS", activity.packageName)
                        != PackageManager.PERMISSION_GRANTED) continue;
            if (launch(new Intent(view).setClassName(activity.packageName, activity.name))) return true;
        }
        return false;
    }

    private boolean launch(Intent candidate) {
        try {
            startActivity(candidate);
            return true;
        } catch (RuntimeException unavailable) {
            return false;
        }
    }
}
