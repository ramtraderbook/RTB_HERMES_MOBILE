#!/usr/bin/env bash
# RTB Hermes Mobile — guarded, repo-local toolchain install (F1 Batch A, docs/f0-change-and-rollback-plan.md).
# Installs JDK 17, Android SDK 36 and 37 and Flutter 3.47.1 under .toolchain/ only. No machine PATH/registry changes.
# Rollback: delete .toolchain/ (and the Flutter/Dart settings files it may create under %APPDATA%).
set -euo pipefail

# KiB. 10*1024*1024 KiB is the 10 GB floor on the volume that holds the repo.
require_free_kb() {
  local target="$1"
  local floor_kb="$2"
  local avail
  avail="$(df -Pk "$target" | awk 'NR==2 {print $4}')"
  if [ -z "${avail:-}" ] || [ "$avail" -lt "$floor_kb" ]; then
    echo "refusing to start: free space below 10 GB on $target" >&2
    return 12
  fi
}

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  return 0
fi

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; TC="$ROOT/.toolchain"; DL="$TC/downloads"; EV="$TC/evidence"
require_free_kb "$ROOT" "$((10 * 1024 * 1024))"
mkdir -p "$DL" "$EV"
# Pins are publisher checksums, checked with sha256sum -c. Recorded here; not downloaded.
# JDK: Adoptium Temurin release .sha256.txt.
# Android cmdline-tools: the Android repository checksum.
# Flutter: the stable Windows archive checksum.
JDK_URL="https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_x64_windows_hotspot_17.0.21.1_2.zip"
CLT_URL="https://dl.google.com/android/repository/commandlinetools-win-16111833_latest.zip"
FLUTTER_URL="https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.47.1-stable.zip"
FLUTTER_SHA256="4cbf94fde1f5f8d6b9fc50b2483b57cf2077f61712282c2f4cf92560168f442b"
JDK_SHA256="eafba0944f777abdc74d5aad16049c9b5a1275b6ce99e2939ba9f7f3e6f08c87"
CLT_SHA256="e5885e2e59038c0778a85fc19f01de7ce7c567c105553f7617b936b1e0e87b2b"

snapshot() { # production-environment fingerprint (no secrets)
  {
    echo "## where.exe"; for b in hermes python java flutter dart adb engram; do echo "$b: $(where.exe $b 2>/dev/null | tr '\n' ';')"; done
    echo "## machine PATH sha256"; powershell -NoProfile -Command "[Environment]::GetEnvironmentVariable('Path','Machine')" | sha256sum
    echo "## user PATH sha256"; powershell -NoProfile -Command "[Environment]::GetEnvironmentVariable('Path','User')" | sha256sum
    echo "## env names"; for v in JAVA_HOME ANDROID_HOME ANDROID_SDK_ROOT; do echo "$v(machine)=$(powershell -NoProfile -Command "[Environment]::GetEnvironmentVariable('$v','Machine')")"; echo "$v(user)=$(powershell -NoProfile -Command "[Environment]::GetEnvironmentVariable('$v','User')")"; done
    echo "## scheduled tasks"; powershell -NoProfile -Command "Get-ScheduledTask | Where-Object {\$_.TaskName -match 'Hermes|RTB|rtb|Nautilus|MT5'} | Select-Object TaskName,State | Format-Table -HideTableHeaders | Out-String -Width 200"
    echo "## processes"; tasklist | grep -iE 'python|terminal64|engram|hermes' | awk '{print $1}' | sort | uniq -c
  } 2>&1
}

ORIG_PATH="$PATH"
echo "== before"; snapshot > "$EV/before.txt"
fetch() { [ -s "$DL/$2" ] || curl -fL --retry 3 -o "$DL/$2" "$1"; }
fetch "$JDK_URL" jdk.zip; fetch "$CLT_URL" clt.zip; fetch "$FLUTTER_URL" flutter.zip
echo "$FLUTTER_SHA256  $DL/flutter.zip" | sha256sum -c -
echo "$JDK_SHA256  $DL/jdk.zip" | sha256sum -c -
echo "$CLT_SHA256  $DL/clt.zip" | sha256sum -c -
sha256sum "$DL"/*.zip > "$EV/download-sha256.txt"

if [ ! -x "$TC/jdk/bin/java.exe" ]; then rm -rf "$TC/jdk.tmp"; mkdir -p "$TC/jdk.tmp"; unzip -q "$DL/jdk.zip" -d "$TC/jdk.tmp"; mv "$TC/jdk.tmp"/jdk-* "$TC/jdk"; rm -rf "$TC/jdk.tmp"; fi
if [ ! -d "$TC/android-sdk/cmdline-tools/latest" ]; then mkdir -p "$TC/android-sdk/cmdline-tools"; unzip -q "$DL/clt.zip" -d "$TC/android-sdk/cmdline-tools"; mv "$TC/android-sdk/cmdline-tools/cmdline-tools" "$TC/android-sdk/cmdline-tools/latest"; fi
if [ ! -f "$TC/flutter/bin/flutter.bat" ]; then unzip -q -n "$DL/flutter.zip" -d "$TC"; fi

mkdir -p "$TC/gradle" "$TC/android-user" "$TC/pub-cache"
cat > "$TC/gradle/gradle.properties" <<'EOF'
# RTB guardrails: no daemon, bounded workers and heap (production host).
org.gradle.daemon=false
org.gradle.workers.max=4
org.gradle.jvmargs=-Xmx3g -XX:MaxMetaspaceSize=768m
kotlin.daemon.jvmargs=-Xmx1g
EOF

# shellcheck source=/dev/null
source "$ROOT/tool/rtb/env.sh"
SDKM="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager.bat"
yes | "$SDKM" --sdk_root="$ANDROID_HOME" --licenses > "$EV/sdk-licenses.txt" 2>&1 || true
# cmdline-tools 23+ delegates to the `android` CLI, which uses slash package paths.
"$SDKM" --sdk_root="$ANDROID_HOME" "platform-tools" "platforms/android-36" "platforms/android-37" "build-tools/37.0.0" "ndk/28.2.13676358" > "$EV/sdk-install.txt" 2>&1
# Flutter's own NDK auto-provisioning passes `ndk;<ver>`, which the new CLI rejects; pre-stage it here.
[ -f "$ANDROID_HOME/ndk/28.2.13676358/source.properties" ] || { echo "ndk/28.2.13676358 missing"; exit 8; }
[ -d "$ANDROID_HOME/platforms/android-36" ] || { echo "platforms/android-36 missing"; exit 8; }
[ -d "$ANDROID_HOME/platforms/android-37" ] || { echo "platforms/android-37 missing"; exit 8; }
flutter --disable-analytics > /dev/null 2>&1 || true
dart --disable-analytics > /dev/null 2>&1 || true
flutter --version > "$EV/flutter-version.txt" 2>&1
java -version > "$EV/java-version.txt" 2>&1
flutter doctor -v > "$EV/flutter-doctor.txt" 2>&1 || true

echo "== after"; ( export PATH="$ORIG_PATH"; unset JAVA_HOME ANDROID_HOME ANDROID_SDK_ROOT; snapshot ) > "$EV/after.txt"
if diff <(sed '/## processes/,$d' "$EV/before.txt" | tr -d '\r') <(sed '/## processes/,$d' "$EV/after.txt" | tr -d '\r') > "$EV/env-diff.txt"; then echo "PRODUCTION ENV UNCHANGED"; else echo "PRODUCTION ENV DIFF — see $EV/env-diff.txt"; exit 9; fi
du -sh "$TC" | tee "$EV/size.txt"
echo "TOOLCHAIN OK"
