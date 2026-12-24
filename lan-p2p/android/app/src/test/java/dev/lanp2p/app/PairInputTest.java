package dev.lanp2p.app;

import java.util.Objects;

/** Run with ./test-pair-input.sh. Uses only the local JDK, no emulator or Android APIs. */
public final class PairInputTest {
    public static void main(String[] args) {
        groupedInputsKeepLeadingZeros();
        addressSupportsDefaultAndCustomPorts();
        System.out.println("PairInput tests passed");
    }

    private static void check(String expected, String actual) {
        if (!Objects.equals(expected, actual)) throw new AssertionError("Expected " + expected + ", got " + actual);
    }

    private static void groupedInputsKeepLeadingZeros() {
        for (String input : new String[]{"00123456", "0012 3456", "0012-3456", "0012 3456"}) {
            check("00123456", PairInput.digits(input));
        }
        for (String invalid : new String[]{"", "1234567", "001234567", "0012?3456", "0012abcd"}) {
            check(null, PairInput.digits(invalid));
        }
    }

    private static void addressSupportsDefaultAndCustomPorts() {
        check("192.168.1.2:47831", PairInput.address(" 192.168.1.2 "));
        check("10.0.2.2:47832", PairInput.address("10.0.2.2:47832"));
        check("[::1]:1234", PairInput.address("[::1]:1234"));
        for (String invalid : new String[]{"", "10.1.5", "10.0.1.256", "0.0.0.0", "10.0.0.1:",
                "10.0.0.1:0", "10.0.0.1:65536", "10.0.0.1:abc", "not-an-address"}) {
            check(null, PairInput.address(invalid));
        }
    }
}
