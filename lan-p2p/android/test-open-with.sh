#!/usr/bin/env bash
# Run against the installed app. Query the resolver without opening any user data.
set -euo pipefail
match() {
    local expected="$1" action="$2" type="$3" uri="$4"
    local -a args=(cmd package query-activities --brief -a "android.intent.action.$action" -c android.intent.category.DEFAULT)
    if [[ -n "$type" ]]; then args+=(-t "$type"); fi
    if [[ -n "$uri" ]]; then args+=(-d "$uri"); fi
    local result found=no
    result=$(adb shell "${args[@]}")
    if grep -qF 'dev.lanp2p.app/.SharePopupActivity' <<<"$result"; then found=yes; fi
    if grep -qF 'dev.lanp2p.app/.MainActivity' <<<"$result"; then
        echo "Launcher incorrectly registered as a share target"
        return 1
    fi
    printf '%-5s %-38s expected=%s found=%s\n' "$action" "$type" "$expected" "$found"
    [[ "$expected" == "$found" ]]
}
for mime in video/mp4 application/pdf application/zip image/jpeg audio/mpeg text/plain application/octet-stream application/vnd.android.package-archive; do
    match yes VIEW "$mime" content://downloads/all_downloads/73482573
done
match yes VIEW application/x-sample content://example.fileprovider/items/1
match yes VIEW "" content://com.android.providers.downloads.documents/document/73482573
match yes SEND video/mp4 ""
match yes SEND_MULTIPLE image/jpeg ""
match no VIEW text/html https://example.org/download
match no VIEW application/pdf file:///sdcard/Download/example.pdf
match no VIEW "" content://unrelated.example/item/1
