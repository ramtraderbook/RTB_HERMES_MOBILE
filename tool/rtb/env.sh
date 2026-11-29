# RTB Hermes Mobile — script-scoped build environment (source me: `source tool/rtb/env.sh`).
# Everything lives under the gitignored repo-local .toolchain/. Nothing here touches machine/user
# PATH or registry, so production services (Hermes, RTB-Flow, RTB-MT5) keep resolving the same binaries.
RTB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# The local gate may select the installed toolchain from the same Git clone.
TC="${RTB_TOOLCHAIN_DIR:-$RTB_ROOT/.toolchain}"
export JAVA_HOME="$TC/jdk"
export ANDROID_HOME="$TC/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export ANDROID_USER_HOME="$TC/android-user"
export GRADLE_USER_HOME="$TC/gradle"
export PUB_CACHE="$TC/pub-cache"
export FLUTTER_ROOT="$TC/flutter"
export FLUTTER_SUPPRESS_ANALYTICS=true
export DART_SUPPRESS_ANALYTICS=true
export CI=true
export PATH="$JAVA_HOME/bin:$FLUTTER_ROOT/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
