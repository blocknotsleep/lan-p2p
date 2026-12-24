package dev.lanp2p.app;

import java.net.DatagramPacket;
import java.net.InetAddress;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

public final class DiscoveryEndpointTest {
    private static final String TAG = "0123456789abcdef";
    private static final String NAME = "LANP2P-" + TAG + "-4439";
    private static final String IP = "172.16.1.25";
    private static final String TARGET = IP + ":47831";

    private static void check(String expected, String actual) {
        if (!Objects.equals(expected, actual)) throw new AssertionError("Expected " + expected + ", got " + actual);
    }

    private static byte[] raw(String s) { return s.getBytes(StandardCharsets.US_ASCII); }

    public static void main(String[] args) throws Exception {
        Map<String, byte[]> txt = new HashMap<>();
        txt.put("v", raw("1"));
        txt.put("id", raw(TAG));
        txt.put("ip", raw(IP));
        InetAddress v4 = InetAddress.getByName(IP);
        InetAddress v6 = InetAddress.getByName("fe80::1234");
        InetAddress other = InetAddress.getByName("192.168.1.8");
        check(TARGET, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v4), 47831));
        check(TARGET, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v6), 47831));
        check(IP + ":60000", DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(other, v4), 60000));
        check(null, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v6, other), 47831));
        check(null, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(), 47831));
        check(null, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v4), 65536));
        check(null, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v4), 0));
        check(null, DiscoveryEndpoint.candidate(TAG, "LANP2P-bad-id", txt, List.of(v4), 47831));
        check(null, DiscoveryEndpoint.candidate(TAG, NAME, Map.of(), List.of(v4), 47831));
        txt.put("v", raw("2"));
        check(null, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v4), 47831));
        txt.put("v", raw("1"));
        txt.put("id", raw("ffffffffffffffff"));
        check(null, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v4), 47831));
        txt.put("id", raw(TAG));
        for (String invalid : new String[]{"localhost", "127.0.0.1", "192.168.0.256", "172.15.2.2",
                "172.32.2.2", "10.0.1.3:9", " 10.0.1.2", "255.255.255.255", "[::1]",
                "224.0.0.251", "8.8.8.8", "0.0.0.0", "192.168.2.5\n", "192.168.02.5", ""}) {
            txt.put("ip", raw(invalid));
            check(null, DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v6), 47831));
        }
        for (String valid : new String[]{"172.16.1.1", "172.31.1.1", "192.168.5.2", "10.0.1.2", "169.254.5.6"}) {
            txt.put("ip", raw(valid));
            check(valid + ":47831", DiscoveryEndpoint.candidate(TAG, NAME, txt, List.of(v6), 47831));
        }
        checkHints(v4);
        System.out.println("DiscoveryEndpoint and AddressHints tests passed");
    }

    private static void checkHints(InetAddress v4) throws Exception {
        AddressHints hints = new AddressHints(TAG);
        String text = "LANP2P/1 " + TAG;
        byte[] data = raw("pre" + text + "tail");
        DatagramPacket offset = new DatagramPacket(data, 3, raw(text).length, v4, 57991);
        check(TARGET, hints.endpoint(offset));
        for (String message : new String[]{text + "\n", text + " ", text.substring(1),
                "LANP2P/1  " + TAG, "LANP2P/1 " + TAG.toUpperCase(java.util.Locale.ROOT),
                "LANP2P/1 1234567890123456", text + " 192.168.2.3:9", text + "\0",
                text + "x".repeat(96)}) {
            byte[] bytes = raw(message);
            check(null, hints.endpoint(new DatagramPacket(bytes, bytes.length, v4, 47832)));
        }
        for (String invalid : new String[]{"127.0.0.1", "0.0.0.0", "224.0.0.251", "8.8.8.8",
                "172.32.1.2", "fe80::1234", "::1", "fc00::1"}) {
            offset.setAddress(InetAddress.getByName(invalid));
            check(null, hints.endpoint(offset));
        }
        for (String valid : new String[]{"172.16.1.1", "192.168.5.2", "10.0.1.2", "169.254.5.6"}) {
            offset.setAddress(InetAddress.getByName(valid));
            check(valid + ":47831", hints.endpoint(offset));
        }
        hints.close();
    }
}
