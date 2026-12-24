package dev.lanp2p.app;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.LinkedHashMap;
import java.util.Map;

/** Paired identities and authenticated status. UI snapshots are produced by the view model. */
final class PairedDevices {
    static final class Peer {
        final String id, name, nickname, tag;
        final long expires;
        final boolean autoAccept;
        String address;
        PresenceMonitor.State state = PresenceMonitor.State.SEARCHING;
        PresenceMonitor.Offer incoming;

        Peer(JSONObject item) throws JSONException {
            id = item.getString("id");
            name = item.getString("name");
            nickname = item.optString("nickname");
            address = item.getString("address");
            tag = item.getString("peerTag");
            expires = item.getLong("expires");
            autoAccept = item.optBoolean("autoAccept", false);
        }

        String title() { return nickname.isEmpty() ? name : nickname; }
        String shortId() { return id.substring(0, 12); }
        boolean online() {
            return state == PresenceMonitor.State.ONLINE || state == PresenceMonitor.State.PENDING;
        }
        boolean expired() {
            return expires <= System.currentTimeMillis() / 1000 || state == PresenceMonitor.State.DENIED
                    || state == PresenceMonitor.State.EXPIRED;
        }
        String status() {
            return switch (state) {
                case ONLINE -> "在线";
                case PENDING -> "有文件待收";
                case SEARCHING -> "连接中";
                case OFFLINE -> "离线";
                case EXPIRED -> "已过期";
                case DENIED -> "已解除";
            };
        }
    }


    final Map<String, Peer> devices = new LinkedHashMap<>();

    static Map<String, Peer> parse(JSONArray entries) throws JSONException {
        Map<String, Peer> next = new LinkedHashMap<>();
        for (int i = 0; i < entries.length(); i++) {
            Peer peer = new Peer(entries.getJSONObject(i));
            if (peer.id.matches("[0-9a-f]{64}")) next.put(peer.id, peer);
        }
        return next;
    }


    void updatePresence(String id, PresenceMonitor.State state, String address, PresenceMonitor.Offer offer) {
        Peer peer = get(id);
        if (peer == null) return;
        peer.state = state;
        peer.address = address;
        peer.incoming = offer;
    }

    String label(Peer p) {
        for (Peer other : devices.values()) {
            if (other != p && other.title().equals(p.title())) return p.title() + " · " + p.id.substring(0, 4);
        }
        return p.title();
    }

    Peer get(String id) { return devices.get(id); }

}
