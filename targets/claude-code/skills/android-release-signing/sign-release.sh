#!/usr/bin/env bash
# Template: copy to scripts/sign-release.sh in a project, add its licence header and set the values below.
# Builds a signed release APK named <App>-<version>.apk, with the version from the root VERSION file. Asks for the
# keystore password at the terminal, keeps it only in this process's environment for the build, and never writes it
# to disk.
set -euo pipefail

# Per project: the app name for the APK file, the ignored properties file, the password variable the Gradle build
# reads, and the release command and the APK it writes. Paths are relative to the repository root.
app_name=App
props=android/keystore.properties
password_var=APP_SIGNING_PASSWORD
# The release command must not leave a Gradle daemon running: it would inherit the password in its environment and
# outlive this script by hours. Pass --no-daemon to Gradle itself, not to a wrapper that starts its own Gradle.
release_cmd=(bash -c 'npm run android:sync && cd android && ./gradlew --no-daemon assembleRelease')   # or: (./gradlew --no-daemon assembleRelease)
release_output=android/app/build/outputs/apk/release/app-release.apk
sdk_properties=android/local.properties

cd "$(dirname "$0")/.."
if [[ $# -gt 0 ]]; then
  echo "usage: $0" >&2
  exit 2
fi

version=$(tr -d '[:space:]' < VERSION)
if [[ ! "$version" =~ ^[0-9]+\.[0-9]{1,2}\.[0-9]{1,2}$ ]]; then
  echo "VERSION must be MAJOR.MINOR.PATCH with MINOR and PATCH below 100; found '$version'." >&2
  exit 1
fi
output="$(dirname "$release_output")/$app_name-$version.apk"

if [[ ! -t 0 ]]; then
  echo "Run this in a terminal: it asks for the keystore password." >&2
  exit 1
fi
if [[ ! -f "$props" ]]; then
  echo "$props is missing. Copy its .example and set storeFile and keyAlias." >&2
  exit 1
fi
if grep -qE '^[[:space:]]*(storePassword|keyPassword)[[:space:]]*[=:]' "$props"; then
  echo "$props contains a password, which this script would ignore. Remove those lines first." >&2
  exit 1
fi

value() { sed -nE "s/^[[:space:]]*$1[[:space:]]*[=:][[:space:]]*//p" "$props" | tail -n 1; }
store=$(value storeFile)
alias=$(value keyAlias)
[[ "$store" == "~/"* ]] && store="$HOME/${store:2}"
[[ "$store" == /* ]] || store="$(dirname "$props")/$store"
if [[ ! -f "$store" ]]; then
  echo "The keystore named by storeFile does not exist." >&2
  exit 1
fi

read -rs -p "Keystore password: " password
echo
export "$password_var=$password"
unset password
trap 'unset "$password_var"' EXIT

# Check the password before the long build, when a JDK keytool can be found.
keytool=$(command -v keytool || true)
[[ -z "$keytool" && -n "${JAVA_HOME:-}" && -x "$JAVA_HOME/bin/keytool" ]] && keytool="$JAVA_HOME/bin/keytool"
if [[ -n "$keytool" ]]; then
  if ! "$keytool" -list -keystore "$store" -alias "$alias" -storepass:env "$password_var" >/dev/null 2>&1; then
    echo "Wrong password, or the keystore has no key named $alias." >&2
    exit 1
  fi
fi

"${release_cmd[@]}"
unset "$password_var"
mv -f "$release_output" "$output"

# Confirm the APK is signed, when the SDK's apksigner can be found.
sdk=${ANDROID_HOME:-$(sed -nE 's/^sdk\.dir=//p' "$sdk_properties" 2>/dev/null || true)}
apksigner=$(ls -d "$sdk"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -n 1 || true)
if [[ -n "$apksigner" ]]; then
  "$apksigner" verify --print-certs "$output" | grep -E 'DN|SHA-256'
fi
echo "Signed: $output"
