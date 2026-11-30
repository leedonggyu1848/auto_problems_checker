# Implementation boundaries

The Flutter app uses the v3 UI: wrong numbers only, uncertain answers count as wrong, and no required review queue. Answer-key extraction remains editable and requires confirmation before saving.

Two structures were considered: screens calling HTTP and files directly, or screens using a single application controller with separate domain and infrastructure modules. The second keeps grading independent of widgets and gives persistent state one owner.

- `domain/models.dart`: immutable answer keys, parsed readings, grade items, and saved results.
- `domain/grading_engine.dart`: strict CSV parsing, normalization, edit distance, conservative O/X grading.
- `data/vlm_provider.dart`: provider-specific requests. Student requests receive image bytes and expected indices, never the answer key or student name.
- `data/local_store.dart`: atomic local JSON snapshots and original image files.
- `data/api_settings.dart`: Keychain/Keystore credentials, runtime injection, and imported settings.
- `app_controller.dart`: loading, mutations, failure recovery, and persistence.
- `ui/`: adaptive navigation and feature screens. Widgets own only temporary input and selection state.

Free-layout photos keep whole-page context. This version resizes and JPEG-encodes images locally without OCR, automatic question crops, perspective correction, or sprite packing. Whole-page previews are explicit before upload. Token savings are not guaranteed. Original files remain available for result inspection and retry. There is no automatic second inference or automatic request retry.

A successful response with ambiguous, malformed, missing, or near-matching words produces wrong items with reasons. A failed HTTP request produces a recoverable error, not a zero score. Results snapshot the selected key and original photo. Changed answer keys do not rewrite previous results.

Each completed unit is committed: UI specification, Flutter/domain foundation, provider/storage integration, app UI, and CI/documentation. Tests cover conservative grading, provider payload isolation, persistence, and user flows. Android CI builds an installable release APK with the debug signing key for testing, not Play Store distribution.

## Build verification

Local analysis and 11 domain, data, and widget tests pass. The first GitHub Actions attempt was refused because of the account payment/spending restriction. After the user made the repository public, CI started and the macOS build passed on a clean runner. Local Xcode has a framework symbol mismatch.

Android setup explicitly installs supported SDK packages because the setup action defaults to the removed `tools` package. The build uses JDK 21 because the current Android lint implementation calls `List.removeLast()`, which is unavailable on JDK 17. Application Java bytecode targets remain at Java 17. Android APK verification runs after these fixes.
