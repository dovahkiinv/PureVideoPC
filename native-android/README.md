# PureVideo Native (Android TV + phone)

This is the beginning of a separate Kotlin/Jetpack Compose Android client. It is intentionally kept alongside the Flutter app so the existing Windows client and Flutter Android client remain untouched during the migration.

The current `0.1.0` preview is an early functional slice:

- Android TV uses a left navigation column and focusable movie cards for remote/D-pad navigation.
- Phones use a bottom navigation bar and an adaptive movie grid.
- The home and search screens read catalog data from Docchi.pl, Bajeczki.org, and public/guest Obejrzyj.to pages.
- Watchlist and watched history are saved locally on the device.
- Login, other providers, cross-device synchronization, details, and playback are still being migrated.

The native application uses a separate application ID (`io.github.majusss.purevideo.nativeclient`) so it can be installed beside the existing PureVideo app while it is being developed.

## Build

Open this directory (`native-android`) in Android Studio and let Gradle sync. Use an Android TV emulator for the TV layout or a phone emulator for the phone layout. The project compiles against Android API 36, targets API 35, and supports Android 7.0 / API 24 and newer.
