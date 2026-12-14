# PureVideo na PC (Windows / Linux)

Port PureVideo v1.0.114 na komputer. Oryginalna aplikacja
istniała tylko jako APK na Androida/TV — tutaj masz źródło z dodanymi
platformami `windows/` i `linux/` oraz poprawkami kompatybilności z desktopem.

## Jak uzyskać gotowy program (.exe)

### Opcja A — GitHub Actions (nic nie instalujesz, ~10 min)

1. Załóż darmowe konto na [github.com](https://github.com) i utwórz nowe,
   puste repo (np. `purevideo-pc`) — **bez** README.
2. Wgraj pliki projektu:
   - **Prosto z GitHuba:** rozpakuj zip → usuń folder `.git` → w repo na
     GitHubie kliknij *Add file → Upload files* → przeciągnij cały rozpakowany
     projekt → *Commit changes*. (GitHub pozwala wgrać limitowaną liczbę
     plików naraz — jeśli odmówi, użyj wariantu poniżej.)
   - **Przez git (pełna historia):** rozpakuj zip, w folderze projektu:
     ```
     git remote set-url origin https://github.com/TwojaNazwa/purevideo-pc.git
     git push -u origin master
     ```
   - **Przez GitHub Desktop (najłatwiejsze dla początkujących):** zainstaluj
     GitHub Desktop → *File → Add local repository* → wskaż rozpakowany
     folder (bez usuwania `.git`) → *Publish repository*.
3. Po pushu odpali się sam workflow **Build PureVideo Desktop** (albo wejdź
   w zakładkę *Actions* i kliknij *Run workflow*).
4. Po ~10 minutach w *Artifacts* pobierz **PureVideo-Windows** (zip) —
   rozpakuj i uruchom `PureVideo.exe`. Dostępne jest też **PureVideo-Linux**.

Artefakty GitHuba są bezpłatne dla repo publicznych.

### Opcja B — budujesz lokalnie na Windows

Wymagania: [Flutter SDK](https://docs.flutter.dev/get-started/install/windows)
oraz Visual Studio 2022 z komponentem **„Desktop development with C++"**
(oraz Windows SDK).

```
flutter pub get
flutter build windows --release
```

Gotowy program: `build\windows\x64\runner\Release\PureVideo.exe`
(cały folder `Release` jest samodzielny — skopiuj go razem).

### Linux

```
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev
flutter pub get
flutter build linux --release
```

Program: `build/linux/x64/release/bundle/` (uruchamiaj `purevideo`).

## Co działa na PC

- Wszystkie repozytoria: Filman, Ekino, ObejrzyjTo, Bajeczki + własne źródła
- Odtwarzanie wideo (media_kit / libmpv), biblioteka, historia oglądania
- Logowanie na Filmanie przez wbudowaną przeglądarkę (WebView2 —
  jest wbudowany w Windows 10/11)
- wbudowany resolver Pythona (serwer `localhost:8080`) — startuje przy
  pierwszym uruchomieniu razem z aplikacją; **zezwól w zaporysie sieciowej**,
  gdy Windows zapyta o dostęp `PureVideo.exe`
- sprawdzanie i instalowanie aktualizacji Windows z paczki ZIP (wymaga folderu
  aplikacji z prawem zapisu)

## Synchronizacja PureVideo Sync

Na Windows wybierz **Ustawienia → Synchronizacja listy → Pokaż kod do logowania telefonem**. Zalogowany do PureVideo Sync telefon z Androidem skanuje QR, a następnie wpisuje sześciocyfrowy kod wyświetlony obok niego, aby zatwierdzić dostęp. Hasło ani długotrwały token nie znajdują się w kodzie QR. Dodania i usunięcia z „Mojej listy” są synchronizowane automatycznie; otwarta aplikacja pobiera zmiany co dwie minuty oraz po wznowieniu.

## Aktualizacje Windows

Aplikacja sprawdza aktualizacje przy uruchomieniu oraz przez **Ustawienia →
Aplikacja → Aktualizacje**. Wpis Windows trafia do sekcji `windows.release` w
`app_updates.json`; link musi wskazywać publiczną paczkę ZIP z GitHub Release.

Workflow **Build PureVideo Desktop** tworzy artefakt `PureVideo-Windows-Update-Package`.
Po pobraniu i rozpakowaniu artefaktu Actions umieść znajdujący się w nim
`PureVideo-Windows-Update.zip` jako asset GitHub Release, a następnie uzupełnij
własny manifest, przykładowo:

```json
"windows": {
  "release": {
    "id": "v1.0.115",
    "name": "PureVideo Windows 1.0.115",
    "version": "1.0.115",
    "buildNumber": 115,
    "description": "Opis zmian",
    "channel": "release",
    "sourceType": "release_asset",
    "sourceLabel": "v1.0.115 • PureVideo-Windows-Update.zip",
    "downloadUrl": "https://github.com/dovahkiinv/PureVideoPC/releases/download/v1.0.115/PureVideo-Windows-Update.zip",
    "isZip": true
  }
}
```

Przed kolejną wersją zwiększ `version` w `pubspec.yaml`; do wpisu manifestu
wstaw tę samą wersję i numer buildu. Aplikacja zamknie się na chwilę podczas
podmiany plików i uruchomi ponownie. Nie instaluj jej w chronionym folderze
systemowym, np. `Program Files`.

## Czego nie ma na PC (aplikacja się nie wywala — po prostu wyłączone)

- **Chromecast** — przycisk Cast jest nieczynny (ikona wyszarzona)
- **Picture-in-Picture** — brak na desktopie
- **Powiadomienia systemowe** odtwarzacza (audio_service tylko na Androidzie)
- **Automatyczny aktualizator na Linuxie** — aktualizacje Linux nadal wymagają
  pobrania nowego buildu ręcznie
- **Firebase Analytics / Crashlytics** — wyłączone na Windows; PureVideo Sync działa osobno przez Firebase REST API i Cloud Functions

## Lista poprawek portowych (vs. oryginał)

1. `.gitignore`: usunięta blokada `/windows` („only for testing purposes") —
   bez niej CI nie miałoby czego budować
2. `media_service.dart`: `late final` audio handler → bezpieczny fallback
   na desktopie (wcześniej `LateInitializationError` przy otwarciu każdego
   filmu)
3. `CastContext.showCastChooserDialog()`: błąd braku wtyczki Cast pochwycony
4. `pip dispose` (Picture-in-Picture): błędy asynchroniczne pochwycone
5. `app_update_service`: kontrola aktualizacji APK na Androidzie oraz
   instalacja paczek ZIP na Windowsie; Linux nadal aktualizowany ręcznie
6. `player_screen`: jasność ekranu — błąd na Linuksie pochwycony
7. Nazwy: `PureVideo.exe`, tytuł okna „PureVideo" (było „purevideo")
8. Dodany workflow `.github/workflows/build-windows.yml`
9. Usunięty domyślny `test/widget_test.dart` (niekompatybilny z projektem)

Źródło nadal licencjonowane na warunkach oryginalnego repozytorium.
