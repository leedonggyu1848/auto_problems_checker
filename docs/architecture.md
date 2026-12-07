# Implementation boundaries

The Flutter app uses the v3 UI: wrong numbers only, uncertain answers count as wrong, and no required review queue. Answer-key extraction remains editable and requires confirmation before saving.

Two structures were considered: screens calling HTTP and files directly, or screens using a single application controller with separate domain and infrastructure modules. The second keeps grading independent of widgets and gives persistent state one owner.

- `domain/models.dart`: immutable answer keys, parsed readings, grade items, and saved results.
- `domain/answer_key_draft.dart`: reads the extracted reference (contexts, review notes when a context was not understood, conflicting pages flagged) and the person-edited JSON.
- `data/key_photo_picker.dart`: multi-file selection and repeat camera capture with local JPEG preparation.
- `domain/grading_engine.dart`: verdict parsing: unreadable, missing, duplicated or malformed verdicts count as wrong and are marked for checking.
- `data/vlm_provider.dart`: provider-specific requests. Answer-key extraction returns a JSON grading reference with one `context` per question: the complete sentence with the printed answer filled in plus translation; there is no separate answer field and no accepted alternatives. A question gets a `review` note only when the extractor could not understand its context; a person resolves it by editing the JSON and deleting the note. Grading requests send the student's pages with that reference, never the student name, and the model returns per-question verdicts (O/X/?) with reasons. Answers must match the printed answer; punctuation never counts, and an X that differs only by punctuation is turned into O locally.
- `data/local_store.dart`: atomic local JSON snapshots and original image files under `answers/<exam>/<student>/<attempt>/` and answer-key photos under `keys/<exam>/<version>/`.
- `data/photo_export.dart`: validates selected pages from `OriginalViewer` and copies their stored bytes to named temporary files. Android and macOS save to the gallery through Gal and share through the system picker.
- `data/api_settings.dart`: Keychain/Keystore credentials, runtime injection, and imported settings.
- `app_controller.dart`: loading, mutations, failure recovery, and persistence. Student photos are saved as submissions without any API call; answer keys are linked per exam name (`examKeys`; an exam without a link uses the key with the same name), and grading is sent on demand. A result reuses its submission id.
- `ui/`: adaptive navigation and feature screens. Widgets own only temporary input and selection state.

AppController writes new photos before saving the records that reference them. If the state save fails, the controller rolls back the record changes and removes unreferenced files written by that operation. After a photo replacement succeeds, it removes old files only when no record references them.

Free-layout photos keep whole-page context. This version resizes and JPEG-encodes images locally without OCR, automatic question crops, perspective correction, or sprite packing. Whole-page previews are explicit before upload. Token savings are not guaranteed. Original files remain available for result inspection and retry. There is no automatic second inference or automatic request retry.

A successful response with ambiguous, malformed, missing, or near-matching words produces wrong items with reasons. A failed HTTP request produces a recoverable error, not a zero score. Results snapshot the selected key and original photo. Changed answer keys do not rewrite previous results.

Each completed unit is committed: UI specification, Flutter/domain foundation, provider/storage integration, app UI, and CI/documentation. Tests cover conservative grading, provider payload isolation, persistence, and user flows. Android CI builds an installable release APK with the debug signing key for testing, not Play Store distribution.

## Build verification

Local analysis and 11 domain, data, and widget tests pass. The first GitHub Actions attempt was refused because of the account payment/spending restriction. After the user made the repository public, CI started and the macOS build passed on a clean runner. Local Xcode has a framework symbol mismatch.

Android setup explicitly installs supported SDK packages because the setup action defaults to the removed `tools` package. The build uses JDK 21 because the current Android lint implementation calls `List.removeLast()`, which is unavailable on JDK 17. Application Java bytecode targets remain at Java 17. Android APK verification runs after these fixes.

## Multi-page answer keys

The user confirmed that multiple photos belong to one exam. The registration widget owns the temporary ordered photo list and editable merged text. The VLM accepts multiple image blocks in one request; student grading still sends one photo. The key response includes source-page indices. Local merging never renumbers questions, preserves conflicting values as `?`, and reports identical overlap, missing pages, and malformed rows. Existing key validation blocks saving unresolved words. Photo-list edits invalidate prior confirmation. The app limits one answer-key request to 20 images and 12MB of prepared image bytes.

정답지에서 답안 저장으로 전달하는 초기 문제 이름은 AppShell 탐색 상태와 CaptureScreen 인자로 관리한다.

AppController는 정답지 확정 시 기존 사진 경로를 재사용하고, 정답지 등록과 시험 연결 갱신, 대기 시트 제거를 한 번에 저장한다. 저장에 실패하면 세 변경을 함께 되돌린다.

`ui/photo_editor.dart`의 `PhotoEditor`는 두 화면의 초안에서 사진 순서, 선택 위치, 자르기 전 원본, 스캔 상태와 자르기 실패 표시를 저장하고 복원한다. 각 화면은 이름, 텍스트 입력과 편집 대상 ID를 관리한다.

restoreState는 전달받은 시각으로 이전 버전 데이터를 순수 변환한다. data/draft_queue.dart의 DraftQueue는 DraftStore를 사용하는 데이터 계층 구성 요소로, 임시 저장 병합·순차 쓰기·실패 상태를 관리한다. domain 계층은 데이터 저장 구현에 의존하지 않는다. GradingQueue는 전역 전송 슬롯과 단계, 전송 시작 시각 및 경과 시간을 관리한다. AppController는 기존 UI API와 저장·롤백 경계를 유지한다. 답안지·시트 메서드 분리는 저장 트랜잭션 경계 재설계가 필요하여 후속 작업으로 남긴다.

VendorAdapter와 GeminiAdapter/OpenAIAdapter/ClaudeAdapter는 API 주소·인증·모델 목록·요청 본문·응답 파싱·추론 후보를 캡슐화한다. VlmProvider는 재시도·오류 변환·사용량 통지와 공통 요청 흐름을 유지하며, prompts.dart가 기본 프롬프트 템플릿과 자리표시자 검증·치환을 보관한다. 설정에서 고친 프롬프트는 state.json의 `prompts`에 고친 것만 저장되고, AppController가 VlmProvider.promptOverrides로 넘긴다.
