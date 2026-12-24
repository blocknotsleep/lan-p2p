package dev.lanp2p.app;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Map;

/** Untrusted DNS-SD metadata can propose an endpoint, never grant access. */
final class DiscoveryEndpoint {
    private DiscoveryEndpoint() {}

    static boolean matches(String tag, String instance) {
        if (tag == null || !tag.matches("[0-9a-f]{16}") || instance == null) return false;
        String prefix = "LANP2P-" + tag + "-";
        return instance.length() > prefix.length()
                && instance.regionMatches(true, 0, prefix, 0, prefix.length());
    }

    private static String attribute(Map<String, byte[]> txt, String key) {
        byte[] value = txt.get(key);
        return value == null ? "" : new String(value, StandardCharsets.US_ASCII);
    }

    static String candidate(String tag, String instance, Map<String, byte[]> txt,
                            List<InetAddress> hosts, int port) {
        if (!matches(tag, instance) || port < 1 || port > 65535
                || !"1".equals(attribute(txt, "v")) || !tag.equals(attribute(txt, "id"))) {
            return null;
        }
        String ip = attribute(txt, "ip");
        String endpoint = ip + ":" + port;
        if (ip.indexOf(':') >= 0 || !endpoint.equals(PairInput.address(endpoint))) return null;
        // Permit routed private subnets. Do not perform hostname lookups from a TXT record.
        String[] octets = ip.split("[.]");
        int first = Integer.parseInt(octets[0]);
        int second = Integer.parseInt(octets[1]);
        boolean local = first == 10 || (first == 172 && second >= 16 && second <= 31)
                || (first == 192 && second == 168) || (first == 169 && second == 254);
        if (!local) return null;

        // Some older resolvers only report one AAAA record. When they also report A records,
        // the interface chosen by the Mac must match one of those addresses.
        boolean hasIPv4 = false, hasIPv6 = false;
        for (InetAddress host : hosts) {
            if (host instanceof Inet4Address) {
                hasIPv4 = true;
                if (ip.equals(host.getHostAddress())) return endpoint;
            } else if (host != null) {
                hasIPv6 = true;
            }
        }
        return !hasIPv4 && hasIPv6 ? endpoint : null;
    }
}
