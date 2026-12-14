# PureVideo Native (Android TV + phone)

This is the separate Kotlin/Jetpack Compose Android client, developed alongside the Flutter app so the existing Windows and Flutter clients remain untouched during migration. Its application ID (`io.github.majusss.purevideo.nativeclient`) lets it coexist with the existing app.

## Preview scope

- Android TV has a left navigation column and focusable cards for remote/D-pad navigation; phones use bottom navigation and an adaptive movie grid.
- Catalog adapters cover Docchi.pl, Bajeczki.org, Obejrzyj.to, Filman.cc, Ekino.ws, and configured additional sources. Catalog results are grouped across providers where titles match.
- Title details include provider descriptions, film links, seasons and episodes. Direct media links use Media3/ExoPlayer; supported embedded hosts use a WebView fallback.
- The local library supports four profiles, watchlists, history, playback progress and followed series.
- PureVideo Sync supports email/password authentication, QR-device login, profile/watch-history synchronization and token refresh.
- Provider sessions can be opened in a WebView. Session cookies and sync credentials are encrypted at rest with Android Keystore-backed AES-GCM.
- Additional sources can be configured locally or loaded from the public manifest; users can also add their own movie links.

Provider sites can change their markup or access requirements, so catalog and playback availability may vary by source.

## Build and test

Use JDK 17 and Android SDK 36 (including build-tools 36.0.0). From this directory run:

```bash
./gradlew testDebugUnitTest assembleDebug
```

The `Build PureVideo Native Android` GitHub Actions workflow runs the debug unit-test task and builds the preview APK. The project targets API 35 and supports Android 7.0 / API 24 and newer.
