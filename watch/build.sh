#!/usr/bin/env bash
# Build the Instinct 2 app and optionally run it in the Connect IQ simulator (Linux).
#   watch/build.sh            debug build -> bin/InstinctMap.prg, against the local backend (source-local/Backend.mc:
#                             tile-origin/run.sh on this PC, plain HTTP, simulator only)
#   watch/build.sh -s         ... and run it in the simulator (log: bin/sim.log)
#   watch/build.sh -a         autoplay build: runs a button script (Run mode) in the simulator and saves a
#                             screenshot of the watch screen at every "AP SHOT <name>" (bin/shots/<name>.png)
#   watch/build.sh -a map     ... the Map mode script (-a walk: Walk, -a bike: Bike, -a ride / trip / hairpin: rides)
#   watch/build.sh -r         release build (no demo walk)
#   watch/build.sh -m         for the Android companion (../android): the same app, talking to http://127.0.0.1:8770
#                             on the phone through Garmin Connect (source-local/Backend.mc) ->
#                             bin/InstinctMap-phone-instinct2.prg; -m -r is the build for the watch.
#                             DEVICES="instinct2x instinct3solar45mm instincte45mm" (or all): test builds of the same code for the
#                             other 176 x 176 Instincts (2X Solar, 3 Solar: one file for 45 and 50 mm, E 45 mm), from a
#                             generated manifest: manifest.xml stays Instinct 2 only. -s / -a run the first one.
#   watch/build.sh -c         against your deployed backend instead of the local one; combines with the others
#                             (-c -r for the watch). From the environment:
#                               INSTINCT_API_BASE        e.g. https://map.example.com (required with -c)
#                               CF_ACCESS_CLIENT_ID      Cloudflare Access service token (optional: without
#                               CF_ACCESS_CLIENT_SECRET  them no auth headers are sent)
#                             They are written into a private temp dir, shredded on exit. A PRG built with a token
#                             contains it: do not share it.
#   watch/build.sh -e         the Connect IQ Store package of the Android-companion build (Instinct 2 only, release)
#                             -> bin/InstinctMap.iq; -b -e the same as a beta app (its own app id, seen only by the
#                             uploading account) -> bin/InstinctMap-beta.iq. KEY must be your own developer key: the
#                             store takes updates only when signed with the key of the first upload.
# KEY: signing key (PKCS#8 DER). Default: a key generated once in .keys/ (git-ignored).
# OUT: output file (default bin/InstinctMap.prg).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here"
sdk=$(cat ~/.Garmin/ConnectIQ/current-sdk.cfg)
run=0; autoplay=0; release=(); cloud=0; phone=0; export=0; beta=0
while getopts "sarcmeb" o; do
    case $o in
        s) run=1 ;;
        a) run=1; autoplay=1 ;;
        r) release=(-r) ;;
        c) cloud=1 ;;
        m) phone=1 ;;
        e) export=1; release=(-r) ;;
        b) beta=1 ;;
        *) exit 2 ;;
    esac
done
key=${KEY:-$here/.keys/dev.der}
if [[ $export == 1 ]]; then
    # no token and no demo code in a store package; the signing key is for good, so never the generated one
    [[ $cloud == 0 && $autoplay == 0 && $run == 0 && $phone == 0 ]] || { echo "-e goes with -b only" >&2; exit 2; }
    [[ -n ${KEY:-} && -f $KEY ]] || { echo "-e needs KEY=<your developer key, PKCS#8 DER>" >&2; exit 2; }
fi
if [[ ! -f $key ]]; then
    mkdir -p "$(dirname "$key")"
    openssl genrsa 4096 2>/dev/null | openssl pkcs8 -topk8 -inform PEM -outform DER -nocrypt -out "$key"
fi
mkdir -p bin
jungle=monkey.jungle
shift $((OPTIND - 1))
[[ $autoplay == 1 ]] && jungle=monkey-autoplay.jungle
[[ $autoplay == 1 && -n ${1:-} ]] && jungle=monkey-autoplay-$1.jungle
[[ $phone == 1 && $cloud == 1 ]] && { echo "-m and -c exclude each other" >&2; exit 2; }
src=$here/source; out=${OUT:-bin/InstinctMap.prg} # OUT: another file (a release build next to a simulator run)
devices=(instinct2)
if [[ $phone == 1 ]]; then
    read -ra devices <<<"${DEVICES:-instinct2}"
    phone_all=(instinct2 instinct2x instinct3solar45mm instincte45mm)
    [[ ${devices[0]} == all ]] && devices=("${phone_all[@]}")
    ptmp=$(mktemp -d); trap 'rm -rf "$ptmp"' EXIT
    # manifest.xml with the other Instincts among its products, for this build only
    products=$(printf '            <iq:product id="%s"/>\n' "${phone_all[@]}")
    awk -v p="$products" '/<iq:product id="instinct2"\/>/ { printf "%s", p; next } { print }' manifest.xml >"$ptmp/manifest.xml"
    # the chosen jungle on that manifest (a second jungle may not reset project.manifest); its paths made
    # absolute, as a jungle's paths are relative to its own directory
    awk -v m="$ptmp/manifest.xml" -v h="$here" '
        /^project.manifest/ { print "project.manifest = " m; next }
        /^base.sourcePath/ { n = split($3, a, ";"); s = ""; for (i = 1; i <= n; i++) s = s (i > 1 ? ";" : "") h "/" a[i]
                             print "base.sourcePath = " s; next }
        { print }
        END { print "base.resourcePath = " h "/resources" }' "$jungle" >"$ptmp/phone.jungle"
    jungle=$ptmp/phone.jungle
fi
if [[ $cloud == 1 ]]; then
    tmp=$(umask 077 && mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}" instinct-build.XXXXXX)
    trap 'shred -u "$tmp"/* 2>/dev/null || true; rm -rf "$tmp"' EXIT
    : "${INSTINCT_API_BASE:?set INSTINCT_API_BASE, e.g. https://map.example.com}"
    mcstr() { # a Monkey C string literal
        local v=${1//[$'\r\n']/}
        v=${v//\\/\\\\}
        printf '"%s"' "${v//\"/\\\"}"
    }
    headers="{}"
    if [[ -n ${CF_ACCESS_CLIENT_ID:-} ]]; then
        headers="{\"CF-Access-Client-Id\" => $(mcstr "$CF_ACCESS_CLIENT_ID"), \"CF-Access-Client-Secret\" => $(mcstr "${CF_ACCESS_CLIENT_SECRET:-}")}"
    fi
    cat >"$tmp/Backend.mc" <<MC
// generated by build.sh -c - never commit
const API_BASE = $(mcstr "$INSTINCT_API_BASE");
const API_HEADERS = $headers;
MC
    unset headers
    # the generated Backend.mc in place of source-local/
    # (paths in a jungle are relative to that jungle's own directory)
    printf 'base.sourcePath = %s;%s\n' "$src" "$tmp" >"$tmp/cloud.jungle"
    jungle="$jungle;$tmp/cloud.jungle"
fi
echo "Building InstinctMap ($([[ $cloud == 1 ]] && echo "$INSTINCT_API_BASE" || { [[ $phone == 1 ]] && echo 'Android companion'; } || echo 'local backend'))"
if [[ $export == 1 ]]; then
    out=${OUT:-bin/InstinctMap.iq}
    if [[ $beta == 1 ]]; then
        out=${OUT:-bin/InstinctMap-beta.iq}
        etmp=$(mktemp -d); trap 'rm -rf "$etmp"' EXIT
        sed 's/47b82b33-8779-4b4a-be68-eb28978e5407/c9d1f6a2-5b3e-4c8a-9a47-1e6d2b7f0a54/' manifest.xml >"$etmp/manifest.xml"
        awk -v m="$etmp/manifest.xml" -v h="$here" '
            /^project.manifest/ { print "project.manifest = " m; next }
            /^base.sourcePath/ { n = split($3, a, ";"); s = ""; for (i = 1; i <= n; i++) s = s (i > 1 ? ";" : "") h "/" a[i]
                                 print "base.sourcePath = " s; next }
            { print }
            END { print "base.resourcePath = " h "/resources" }' "$jungle" >"$etmp/beta.jungle"
        jungle=$etmp/beta.jungle
    fi
    "$sdk/bin/monkeyc" -e -f "$jungle" -o "$out" -y "$key" -l 0 "${release[@]}"
    echo "$out"
    exit 0
fi
for dev in "${devices[@]}"; do
    [[ $phone == 1 ]] && out=${OUT:-bin/InstinctMap-phone-$dev.prg}
    [[ ${#devices[@]} -gt 1 ]] && echo "  $dev -> $out"
    "$sdk/bin/monkeyc" -d "$dev" -f "$jungle" -o "$out" -y "$key" -l 0 "${release[@]}"
    [[ $dev == "${devices[0]}" ]] && first=$out
done
out=$first
[[ $run == 1 ]] || exit 0

if ! pgrep -f "$sdk/bin/simulator" >/dev/null; then
    # SIMLIBS: a directory of extra libraries the simulator needs on some Linux distributions
    env ${SIMLIBS:+LD_LIBRARY_PATH="$SIMLIBS"} nohup "$sdk/bin/simulator" >/dev/null 2>&1 &
    sleep 8
fi
: >bin/sim.log
"$sdk/bin/monkeydo" "$out" "${devices[0]}" >>bin/sim.log 2>&1 &
pid=$!
[[ $autoplay == 1 ]] || { echo "running (pid $pid), log: $here/bin/sim.log"; exit 0; }

# the watch screen inside the simulator window (window at its default size)
shots=bin/shots
rm -rf "$shots"; mkdir -p "$shots"
seen=0
for ((i = 0; i < ${AP_MAX_S:-120} * 2; i++)); do # AP_MAX_S: the longest an autoplay run may take
    sleep 0.5
    mapfile -t lines < <(grep -a 'AP SHOT' bin/sim.log || true)
    while ((seen < ${#lines[@]})); do
        name=${lines[$seen]##* }
        geo=$(hyprctl clients -j | python3 -c 'import json,sys
c=[c for c in json.load(sys.stdin) if c["class"]=="simulator"][0]
print("%d,%d 176x176" % (c["at"][0]+100, c["at"][1]+195))')
        sleep 0.3
        grim -g "$geo" "$shots/$name.png"
        seen=$((seen + 1))
    done
    grep -aqE 'AP DONE|Encountered an app crash' bin/sim.log && break
done
kill $pid 2>/dev/null || true
grep -av '^AP [0-9]' bin/sim.log || true
ls "$shots"
