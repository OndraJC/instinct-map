#!/usr/bin/env bash
# Build the phone companion for the Instinct 2 app (watch/build.sh -m) and optionally install it.
#   android/build.sh          release APK -> android/bin/InstinctMapCompanion.apk (sideload it: copy to the phone)
#   android/build.sh -i       ... and install it on the phone connected with USB debugging (adb)
#   android/build.sh -e       ... in the Android emulator instead (headless, AVD "companion" from tools/setup-sdk.sh -e),
#                             with this PC's 127.0.0.1:8770 forwarded to it: the Garmin simulator (watch/build.sh
#                             -s or -a ...) then talks to the app in the emulator as the watch to the phone
#   UPLOAD_KEYSTORE=upload.p12 UPLOAD_KEYSTORE_PASSWORD=... android/build.sh -p
#                             the Google Play bundle -> android/bin/InstinctMapCompanion.aab, signed with your upload
#                             key (a PKCS12 keystore, key alias "upload"; Play App Signing re-signs it). The APK stays
#                             signed with the debug key.
#   android/build.sh -t       the core's unit tests
#   android/build.sh -d       the companion's server on this PC (http://127.0.0.1:8770, data in core/build/dev):
#                             the simulator's watch/build.sh -s talks to it as the watch to the phone
# Toolchain: tools/setup-sdk.sh (once; JDK 21, Android SDK, Gradle in ~/Android). Comparing the server with
# tile-origin/server.py: tools/parity.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here"
export JAVA_HOME=${JAVA_HOME_21:-$HOME/Android/jdk-21}
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Android/Sdk}
[[ -x $JAVA_HOME/bin/java && -d $ANDROID_HOME ]] || { echo "run android/tools/setup-sdk.sh first" >&2; exit 1; }
[[ -f local.properties ]] || echo "sdk.dir=$ANDROID_HOME" >local.properties
install=0; emu=0; play=0
while getopts "itdep" o; do
    case $o in
        i) install=1 ;;
        p) play=1 ;;
        e) install=1; emu=1 ;;
        t) exec ./gradlew -q :core:test ;;
        d) exec ./gradlew -q :core:devServer ;;
        *) exit 2 ;;
    esac
done
if [[ $play == 1 ]]; then
    [[ -f ${UPLOAD_KEYSTORE:-} && -n ${UPLOAD_KEYSTORE_PASSWORD:-} ]] ||
        { echo "-p: set UPLOAD_KEYSTORE (the keystore file) and UPLOAD_KEYSTORE_PASSWORD" >&2; exit 1; }
    export UPLOAD_KEYSTORE UPLOAD_KEYSTORE_PASSWORD
    # no daemon and no configuration cache: the password stays in this one process
    ./gradlew -q --no-daemon --no-configuration-cache :app:bundleRelease
    mkdir -p bin
    cp app/build/outputs/bundle/release/app-release.aab bin/InstinctMapCompanion.aab
    echo "bin/InstinctMapCompanion.aab ($(du -h bin/InstinctMapCompanion.aab | cut -f1)), for Google Play"
    exit 0
fi
./gradlew -q :app:assembleRelease
mkdir -p bin
cp app/build/outputs/apk/release/app-release.apk bin/InstinctMapCompanion.apk
echo "bin/InstinctMapCompanion.apk ($(du -h bin/InstinctMapCompanion.apk | cut -f1))"
adb=$ANDROID_HOME/platform-tools/adb
if [[ $emu == 1 ]] && ! "$adb" devices | grep -q '^emulator-'; then
    ANDROID_AVD_HOME=${ANDROID_AVD_HOME:-$HOME/Android/avd} nohup "$ANDROID_HOME/emulator/emulator" -avd companion \
        -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot-save >/dev/null 2>&1 &
    "$adb" wait-for-device
    until [[ $("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r') == 1 ]]; do sleep 2; done
fi
if [[ $install == 1 ]]; then
    "$adb" install -r bin/InstinctMapCompanion.apk
    "$adb" shell am start -n app.instinctmap.companion/.MainActivity >/dev/null
fi
if [[ $emu == 1 ]]; then
    "$adb" forward tcp:8770 tcp:8770
    for _ in $(seq 30); do curl -sf http://127.0.0.1:8770/health >/dev/null && break; sleep 1; done
    echo "emulator: the app on 127.0.0.1:8770 (screenshot: adb exec-out screencap -p >x.png; stop: adb emu kill)"
fi
