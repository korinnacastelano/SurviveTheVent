#!/bin/sh
# Builds SurviveTheVent.apk from this folder with the Android SDK's own tools (no Gradle, no Android Studio).
#   ./build.sh            then:  adb install -r SurviveTheVent.apk
set -e
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$SDK/build-tools/36.0.0"
JAR="$SDK/platforms/android-36/android.jar"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21}"
export PATH="$JAVA_HOME/bin:$PATH"
rm -rf out && mkdir -p out/classes out/gen
"$BT/aapt2" compile --dir res -o out/res.zip
"$BT/aapt2" link -o out/base.apk -I "$JAR" --manifest AndroidManifest.xml out/res.zip --java out/gen
javac -nowarn -Xlint:-deprecation --release 11 -cp "$JAR" -d out/classes $(find src out/gen -name "*.java")
"$BT/d8" --lib "$JAR" --min-api 29 --output out $(find out/classes -name "*.class")
(cd out && zip -q -j base.apk classes.dex)
"$BT/zipalign" -f 4 out/base.apk out/aligned.apk
[ -f debug.keystore ] || keytool -genkeypair -keystore debug.keystore -storepass android -keypass android -alias stv \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Survive the Vent, O=Miami Vice" >/dev/null 2>&1
"$BT/apksigner" sign --ks debug.keystore --ks-pass pass:android --key-pass pass:android --out SurviveTheVent.apk out/aligned.apk
echo "built SurviveTheVent.apk ($(stat -f%z SurviveTheVent.apk) bytes)"
