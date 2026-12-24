package dev.lanp2p.app;

import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

/** Receive-only fallback for routed LANs that block mDNS. No reply or file operation here. */
final class AddressHints implements AutoCloseable {
    private static final int LISTEN_PORT = 47832;
    private static final int MAC_PORT = 47831;
    private final byte[] expected;
    private volatile DatagramSocket socket;
    private volatile boolean closed;

    AddressHints(String tag) {
        if (!tag.matches("[0-9a-f]{16}")) throw new IllegalArgumentException("Invalid peer tag");
        expected = ("LANP2P/1 " + tag).getBytes(StandardCharsets.US_ASCII);
    }

    String endpoint(DatagramPacket packet) {
        InetAddress source = packet.getAddress();
        if (!(source instanceof Inet4Address)
                || !(source.isSiteLocalAddress() || source.isLinkLocalAddress())
                || packet.getLength() != expected.length) return null;
        for (int i = 0; i < expected.length; i++) {
            if (packet.getData()[packet.getOffset() + i] != expected[i]) return null;
        }
        return source.getHostAddress() + ":" + MAC_PORT;
    }

    void listen(Consumer<String> candidate) {
        try (DatagramSocket receiver = new DatagramSocket(null)) {
            socket = receiver;
            if (closed) return;
            receiver.bind(new InetSocketAddress(InetAddress.getByAddress(new byte[4]), LISTEN_PORT));
            byte[] bytes = new byte[96];
            DatagramPacket packet = new DatagramPacket(bytes, bytes.length);
            long next = 0;
            int burst = 0;
            while (!closed) {
                packet.setLength(bytes.length);
                receiver.receive(packet);
                // Bound work even for malformed datagrams, and cap callbacks to one per 4 s.
                if (++burst == 32) {
                    Thread.sleep(250);
                    burst = 0;
                }
                long now = System.nanoTime();
                if (next != 0 && now - next < 0) continue;
                String host = endpoint(packet);
                if (host == null) continue;
                next = now + TimeUnit.SECONDS.toNanos(4);
                if (!closed && NetworkInterface.getByInetAddress(packet.getAddress()) == null) {
                    candidate.accept(host);
                }
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (IOException | SecurityException unavailable) {
            // Closing a listening socket interrupts receive. A busy port is also non-fatal.
        } finally {
            socket = null;
        }
    }

    @Override public void close() {
        closed = true;
        DatagramSocket receiver = socket;
        if (receiver != null) receiver.close();
    }
}
