#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
javac --release 17 -encoding UTF-8 -d "$work" \
    app/src/main/java/dev/lanp2p/app/PairInput.java \
    app/src/main/java/dev/lanp2p/app/AddressHints.java \
    app/src/main/java/dev/lanp2p/app/DiscoveryEndpoint.java \
    app/src/test/java/dev/lanp2p/app/PairInputTest.java \
    app/src/test/java/dev/lanp2p/app/DiscoveryEndpointTest.java
java -cp "$work" dev.lanp2p.app.PairInputTest
java -cp "$work" dev.lanp2p.app.DiscoveryEndpointTest
