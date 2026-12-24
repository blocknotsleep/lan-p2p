package dev.lanp2p.app;

/** No hostname lookup or network access while validating the user's input. */
final class PairInput {
    private PairInput() {}

    static String address(String input) {
        String value = input.trim();
        int separator = value.lastIndexOf(':');
        String host = separator < 0 ? value : value.substring(0, separator);
        String port = separator < 0 ? "47831" : value.substring(separator + 1);
        if (!port.matches("[0-9]{1,5}")) return null;
        int number = Integer.parseInt(port);
        if (number < 1 || number > 65535) return null;
        // Keep the bracketed IPv6 form used by the original address editor.
        if (!host.matches("\\[[0-9a-fA-F:]+\\]")) {
            String[] pieces = host.split("[.]", -1);
            if (pieces.length != 4 || host.equals("0.0.0.0")) return null;
            for (String part : pieces) {
                if (!part.matches("0|[1-9][0-9]{0,2}") || Integer.parseInt(part) > 255) return null;
            }
        }
        return host + ":" + number;
    }

    static String digits(String input) {
        String value = input.replaceAll("[\\s\\p{Zs}\\p{Pd}]+", "");
        return value.matches("[0-9]{8}") ? value : null;
    }
}
