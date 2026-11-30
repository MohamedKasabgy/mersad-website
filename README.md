# MERSAD Company website

Standalone Flutter web application extracted from the verified MERSAD source release. This repository contains only the manager product pages and platform projects; the rider mobile app is a separate repository. Authentication, DTOs, API state and scene rendering are a self-contained snapshot here, with no sibling-directory or Git package dependency.

## Run

Use Flutter stable with Dart3.13 or compatible. From this directory:

```sh
flutter pub get
flutter run -d chrome --target lib/main.dart --dart-define=API_BASE=http://YOUR_MAC.local:8765
```

Replace `YOUR_MAC.local` with the backend Mac's actual mDNS hostname. The phone/browser and backend must be able to reach each other on the same network; `127.0.0.1` is the default for same-machine development only. Keep the API port/base URL aligned with the backend. No account secrets are included. Backend source: [mersad-backend](https://github.com/MohamedKasabgy/mersad-backend).

The sole bootstrap role is `manager`; routes for `rider` and developer datasets are rejected. The website uses authenticated company APIs for fleet, events, reports and settings. It has no mobile platform projects or rider page. The shared class named RiderScene is a vector/native-text renderer used by company source assets; it is not a rider screen.

## Verify

```sh
flutter analyze --no-pub
flutter test --no-pub
flutter build web --release --target lib/main.dart --dart-define=API_BASE=http://YOUR_MAC.local:8765
```

No original-device flash backups, signed app, account data, recordings or database are included. Build and tool outputs are ignored. Design assets and font licenses are included with their source provenance; ownership/redistribution of project artwork must be respected.

## Fresh standalone verification

After this repository was separated: **66 tests passed**, covering fixed product routing, role rejection, authentication lifecycle and shared contracts. Login and the own product page were rendered at 320, 375, 414, 768, 1024, 1280 and 1440 px. `flutter analyze --no-pub` reported no issues. The full web release build passed with `lib/main.dart` as the sole entrypoint.

See `VERIFICATION.json`, `SOURCE_PROVENANCE.json` and `SOURCE_INVENTORY.json` for exact scope and hashes. Existing hardware/golden acceptance from the combined project is not presented as post-split testing. Local build/test logs live under ignored `.validation/`.
