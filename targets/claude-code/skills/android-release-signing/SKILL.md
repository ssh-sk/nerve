---
name: android-release-signing
description: Set up or review Android release signing so the keystore and its password never enter a repository, the password is never stored on disk, and the agent can prepare everything but only the owner can sign. Defaults to a signed APK for Git releases and F-Droid, with no Google Play dependency. Use when a project needs release signing, a signed APK, a key backup or restore, or when bringing an existing project's signing up to this standard.
---

# Android release signing

The owner signs; the agent builds everything around it. The agent prepares the build so that a release needs only the owner typing the keystore password into a terminal prompt.

## Rules

- Never open, print, copy, grep or summarise a keystore, `keystore.properties`, or anything that may hold a password. To learn which keys a properties file has, list names only: `cut -d= -f1 <file>`.
- Never run the signing script or answer its prompt. Never ask for, accept or handle the password, even if it is offered. If the owner wants the password stored in `keystore.properties` instead, explain that any process running as the owner, the agent included, could then read it. Let the owner decide, and never read the file either way.
- Keep an existing key. Never generate a replacement for a project that has shipped a signed build: Android treats an update signed with another key as a different app.
- Never edit or overwrite the owner's real `keystore.properties`. Give the owner the command to run instead.
- Add no Google Play dependency, ever: no Play Services (`com.google.android.gms`), Play Core or in-app updates/reviews (`com.google.android.play`), Firebase or Play Billing. If one is already present, report it. Publishing on Play, when asked for, needs none of them.
- Tracked files carry no personal paths, usernames, machine details, key fingerprints or backup locations. Owner-only steps go in `.notes/`, which is never published.

## The standard

1. **One long-lived key per app.** PKCS12, RSA 4096, SHA256withRSA, validity 10000 days (about 27 years). A certificate cannot be extended later, and every update must carry the same key. A PKCS12 keystore uses one password for the store and the key.
2. **Key outside the repository.** Use a private directory (`chmod 700`), with the keystore at `chmod 600`. `.gitignore` covers `keystore.properties`, `*.jks`, `*.keystore` and `*.p12`.
3. **`keystore.properties` names the key only.** It holds `storeFile` and `keyAlias` and is ignored by Git. `storeFile` may start with `~/` or be absolute. A tracked `keystore.properties.example` holds placeholders only: `storeFile=/path/to/release.p12` and `keyAlias=<alias>`.
4. **Password from the environment.** The Gradle build fills a missing `storePassword` or `keyPassword` from `<APP>_SIGNING_PASSWORD`. Release tasks fail closed, with a message naming what is missing, when the file, a property, the password or the keystore is absent. Debug builds never need any of it.
5. **A signing script** (`scripts/sign-release.sh`, from `sign-release.sh` beside this file). It:
   - prompts with `read -rs`, refuses to run without a terminal, and refuses if the properties file contains a password
   - checks the password with `keytool -storepass:env` before the long build
   - exports the variable only for the build and unsets it after
   - runs Gradle with `--no-daemon`: a daemon inherits the password in its environment and keeps it for hours after the script ends, readable through `/proc` by any process running as the owner. An npm script that calls `./gradlew` without the flag starts one anyway, so call Gradle directly.
   - verifies the result with `apksigner verify --print-certs`
   - builds the APK only; it has no bundle option unless the project opts into Google Play
   - names the signed APK `<App>-<version>.apk`, for example `Notes-1.4.2.apk`, with the version from `VERSION`
6. **One version, in a root `VERSION` file.** A single line, `MAJOR.MINOR.PATCH`, with MINOR and PATCH below 100. Gradle reads it for `versionName` and derives `versionCode` as MAJOR × 10000 + MINOR × 100 + PATCH, so every release installs over the last. The web build, if there is one, reads the same file for its About screen, and the signing script reads it for the APK name. Nothing else holds the version: drop it from a private `package.json`, or check there that it matches. `VERSION` cannot carry a licence header, so list it in `REUSE.toml`. Raise the version before each release.
7. **A short public note** in the README or hosting doc, three lines: the properties file names the keystore and alias, the password comes from `<APP>_SIGNING_PASSWORD`, and the script builds `<App>-<version>.apk`. Add no backup steps and no personal layout.
8. **Owner backup.** Store the keystore as base64 together with its password in the owner's password manager. Neither is any use without the other, and losing either means no further updates.

## Gradle

Groovy (`app/build.gradle`), after loading `keystore.properties` into `signingProperties`:

```groovy
def signingPassword = System.getenv("APP_SIGNING_PASSWORD")
if (signingPassword) {
    ["storePassword", "keyPassword"].each { name ->
        if (!signingProperties.getProperty(name)?.trim()) signingProperties.setProperty(name, signingPassword)
    }
}
```

Kotlin DSL (`app/build.gradle.kts`):

```kotlin
System.getenv("APP_SIGNING_PASSWORD")?.takeIf { it.isNotEmpty() }?.let { password ->
    listOf("storePassword", "keyPassword").forEach { name ->
        if (signingProperties.getProperty(name).isNullOrBlank()) signingProperties.setProperty(name, password)
    }
}
```

Then require `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. When a task whose name contains `release` is in the task graph, fail with a clear message if any is missing or the keystore file does not exist. Create the release `signingConfig` only when all are present.

The version, in Groovy (use `rootProject.file("VERSION")` when the Gradle root is the repository root):

```groovy
def appVersion = rootProject.file("../VERSION").text.trim()
def parts = appVersion =~ /^(\d+)\.(\d{1,2})\.(\d{1,2})$/
if (!parts.matches()) throw new GradleException("VERSION must be MAJOR.MINOR.PATCH with MINOR and PATCH below 100; found '${appVersion}'.")
def appVersionCode = (parts[0][1] as int) * 10000 + (parts[0][2] as int) * 100 + (parts[0][3] as int)
// defaultConfig: versionCode appVersionCode, versionName appVersion
```

Leave Gradle's own output name, `app-release.apk`, unchanged, so other builds of the source (F-Droid's among them) see the standard layout. The signing script renames its own copy.

## Verifying without the owner's key

Never touch the owner's files to test.

1. Make a temporary `git worktree` beside the repository, so relative sibling paths still resolve. The worktree has no ignored `keystore.properties`. Link or copy what the build needs (`node_modules`, `local.properties`).
2. Create a throwaway keystore in the scratchpad with `keytool`, and point a temporary `keystore.properties` in the worktree at it.
3. Drive the prompt through a pseudo-terminal, for example `printf 'pass\n' | script -qec ./scripts/sign-release.sh /dev/null`, and confirm:
   - with no terminal, the script refuses
   - a wrong password stops before the build
   - the right password builds `<App>-<version>.apk`, which `apksigner` verifies, showing the throwaway certificate, and whose `versionName` (`aapt2 dump badging`) matches `VERSION`
   - a malformed `VERSION` stops before the prompt
   - no Gradle daemon holds the variable afterwards. Check names only, never values: `for p in $(pgrep -f GradleDaemon); do tr '\0' '\n' < /proc/$p/environ | cut -d= -f1 | grep -x <VAR>; done` prints nothing
   - without the variable, the release task fails with the clear message
4. Remove the worktree and the throwaway key.

`keytool` comes with any JDK but is often not on `PATH`; Android Studio bundles one in its `jbr/bin`. Put a JDK on `PATH` for `keytool` only. Do not point `JAVA_HOME` at a newer JDK than the Gradle version supports, because the build will fail on class-file versions.

## Owner steps

Write these into the project's `.notes/`, with the project's alias, variable and paths filled in, and give them to the owner in this order.

Create the key, once:

```sh
mkdir -p ~/.android/<publisher> && chmod 700 ~/.android/<publisher>
keytool -genkeypair -storetype PKCS12 -keystore ~/.android/<publisher>/<app>-release.p12 \
  -alias <alias> -keyalg RSA -keysize 4096 -sigalg SHA256withRSA -validity 10000 \
  -dname "CN=<publisher>, O=<publisher>"
chmod 600 ~/.android/<publisher>/<app>-release.p12
cp android/keystore.properties.example android/keystore.properties   # then set storeFile and keyAlias
```

Back up the key, as a secure note next to the password:

```sh
base64 -w0 ~/.android/<publisher>/<app>-release.p12 | wl-copy    # X11: | xclip -selection clipboard
```

Restore it on a new machine: paste the note into a file, then `base64 -d <file> > ~/.android/<publisher>/<app>-release.p12`.

Sign a release: raise `VERSION`, then run `./scripts/sign-release.sh`. The signed `<App>-<version>.apk` goes on the project's Git releases.

Print the certificate fingerprint, which is public: `keytool -list -v -keystore <keystore> -alias <alias>`.

When moving an existing project from passwords in `keystore.properties` to this standard, the owner deletes the password lines without the agent reading them:

```sh
sed -i -E '/^[[:space:]]*(storePassword|keyPassword)[[:space:]]*[=:]/d' android/keystore.properties
```

## F-Droid

F-Droid builds the app from source. By default it signs that build with its own key, so users cannot move between the Git-release APK and the F-Droid build without reinstalling. If the build is reproducible, F-Droid can publish the APK with the developer's signature instead: it checks that its own build matches the signed APK, then ships the developer-signed one. In that case keep the same key, and keep the build deterministic: locked dependencies, pinned toolchains, and no timestamps or machine paths in the output. The metadata lives in the fdroiddata repository, not in the app repository.

## Google Play (only when the owner asks)

Off by default. When a project does opt in:

- Build an App Bundle with `bundleRelease`, and add a `--bundle` option to the script that builds it and skips `apksigner`.
- Enrol in Play App Signing: the local key becomes the upload key and Google signs what it distributes. Keep the upload key to the same standard. An upload key can be reset through Play support; an app signing key cannot.
- Play requires the certificate to stay valid past 22 October 2033; 10000 days covers that.
- Still add no Play library: a store listing does not need Play Services, Play Core or Firebase.

## Report

Report the files changed, the throwaway-key results above, and the owner steps. State plainly that the agent never read the keystore, the properties file or the password.
