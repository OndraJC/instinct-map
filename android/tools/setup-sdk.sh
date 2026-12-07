#!/usr/bin/env bash
# Install what android/ needs to build, in the home folder only (no root, no system packages):
#   ~/Android/jdk-21     Temurin JDK 21 (Gradle 8 does not run on the system's newer Java)
#   ~/Android/Sdk        Android command-line tools, platform-tools (adb), platform and build tools
#   ~/Android/gradle-*   a Gradle distribution, only to (re)generate the wrapper; builds use ./gradlew
#   setup-sdk.sh -e     also the emulator and an Android 35 image, AVD "companion" (screenshots without a phone)
# Idempotent: what is there already is kept. Remove everything: rm -rf ~/Android
set -euo pipefail
root=${ANDROID_ROOT:-$HOME/Android}
sdk=$root/Sdk
jdk=$root/jdk-21
cmdline=13114758   # commandlinetools-linux-<n>_latest.zip (sdkmanager updates itself afterwards if newer)
gradle=8.14.3
platform=36
build_tools=35.0.0   # what AGP 8.13 builds with
mkdir -p "$root"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

if [[ ! -x $jdk/bin/java ]]; then
    echo "JDK 21 -> $jdk"
    curl -fsSL --retry 3 -o "$tmp/jdk.tgz" \
        "https://api.adoptium.net/v3/binary/latest/21/ga/linux/x64/jdk/hotspot/normal/eclipse"
    mkdir -p "$jdk" && tar -xzf "$tmp/jdk.tgz" -C "$jdk" --strip-components=1
fi
export JAVA_HOME=$jdk

if [[ ! -x $sdk/cmdline-tools/latest/bin/sdkmanager ]]; then
    echo "Android command-line tools -> $sdk"
    curl -fsSL --retry 3 -o "$tmp/cl.zip" \
        "https://dl.google.com/android/repository/commandlinetools-linux-${cmdline}_latest.zip"
    mkdir -p "$sdk/cmdline-tools" && rm -rf "$sdk/cmdline-tools/latest"
    unzip -q "$tmp/cl.zip" -d "$tmp/cl" && mv "$tmp/cl/cmdline-tools" "$sdk/cmdline-tools/latest"
fi
sm=$sdk/cmdline-tools/latest/bin/sdkmanager
{ yes || true; } | "$sm" --sdk_root="$sdk" --licenses >/dev/null
"$sm" --sdk_root="$sdk" "platform-tools" "platforms;android-$platform" "build-tools;$build_tools"

if [[ ! -x $root/gradle-$gradle/bin/gradle ]]; then
    echo "Gradle $gradle -> $root/gradle-$gradle"
    curl -fsSL --retry 3 -o "$tmp/gradle.zip" "https://services.gradle.org/distributions/gradle-$gradle-bin.zip"
    unzip -q "$tmp/gradle.zip" -d "$root"
fi
if [[ ${1:-} == -e ]]; then
    image="system-images;android-35;default;x86_64"
    "$sm" --sdk_root="$sdk" "emulator" "$image"
    export ANDROID_HOME=$sdk ANDROID_AVD_HOME=$root/avd
    [[ -d $ANDROID_AVD_HOME/companion.avd ]] ||
        echo no | "$sdk/cmdline-tools/latest/bin/avdmanager" create avd -n companion -k "$image" -d pixel_6 -p "$ANDROID_AVD_HOME/companion.avd"
    # avdmanager -p writes no .ini where the emulator looks for it
    printf 'avd.ini.encoding=UTF-8\npath=%s\npath.rel=companion.avd\ntarget=android-35\n' \
        "$ANDROID_AVD_HOME/companion.avd" >"$ANDROID_AVD_HOME/companion.ini"
fi
echo "done: JAVA_HOME=$jdk ANDROID_HOME=$sdk (android/build.sh sets both)"
