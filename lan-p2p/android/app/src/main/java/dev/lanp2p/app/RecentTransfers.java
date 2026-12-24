package dev.lanp2p.app;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.Uri;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;

/** No Activity references or input grants are stored in history. */
final class RecentTransfers {
    record Entry(String name, String peer, long time, Uri output) {}

    static List<Entry> read(Context context) {
        return load(context.getSharedPreferences("history", Context.MODE_PRIVATE));
    }

    private static List<Entry> load(SharedPreferences store) {
        List<Entry> entries = new ArrayList<>();
        try {
            JSONArray data = new JSONArray(store.getString("items", "[]"));
            for (int i = 0; i < data.length(); i++) {
                JSONObject record = data.getJSONObject(i);
                entries.add(new Entry(record.getString("name"), record.getString("peer"),
                        record.getLong("time"), record.has("uri") ? Uri.parse(record.getString("uri")) : null));
            }
        } catch (JSONException ignored) {
            entries.clear();
        }
        return entries;
    }

    static void persist(Context app,String name,String peer,Uri output) {
        SharedPreferences store = app.getSharedPreferences("history", Context.MODE_PRIVATE);
        List<Entry> entries = load(store);
        entries.add(0, new Entry(name, peer, System.currentTimeMillis(), output));
        if (entries.size() > 30) entries.remove(entries.size() - 1);
        try {
            JSONArray data = new JSONArray();
            for (Entry entry : entries) {
                data.put(new JSONObject().put("name", entry.name).put("peer", entry.peer)
                        .put("time", entry.time).put("uri", entry.output == null ? null : entry.output.toString()));
            }
            store.edit().putString("items", data.toString()).apply();
        } catch (JSONException ignored) {
            // A history write failure must not mark an already committed transfer as failed.
        }
    }

}
