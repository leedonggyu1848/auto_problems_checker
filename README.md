# Wordmark

macOS와 Android에서 영어 주관식 답안을 채점하는 Flutter 앱입니다. API 키는 사용자가 제공합니다. OCR을 사용하지 않습니다.

## 실행

Flutter 3.50.1과 플랫폼 빌드 도구를 설치하세요. Android 빌드는 JDK 21을 사용합니다.

```sh
flutter pub get --enforce-lockfile
flutter run -d macos
# 연결된 Android 기기
flutter run -d <device-id>
```

1. 설정에서 Gemini, OpenAI 또는 Claude를 선택하세요.
2. API 키를 입력하고 **모델 목록 불러오기**를 누르세요. 목록에서 모델을 선택한 뒤 **연결 확인 후 저장**을 누르세요. 저장된 키가 있으면 입력란을 비워 재사용할 수 있습니다. JSON 또는 `.env` 파일을 가져오면 목록을 조회하고 파일의 모델이 목록에 있을 때 선택을 유지합니다.
3. **정답지 사진 여러 장 추가**로 한 시험의 페이지들을 선택하세요. Android에서는 **한 장 촬영 · 추가**를 반복해 모을 수 있습니다. 페이지 순서를 맞추거나 불필요한 사진을 삭제한 뒤 **사진 N장 한 번에 전송 · 정답 추출**을 누르세요.
4. 모든 페이지와 하나로 합쳐진 정답 텍스트를 비교하세요. 같은 번호의 정답이 다르면 `?`로 표시합니다. 중복·페이지 누락 경고를 확인하고 `?`와 잘못된 번호를 수정한 뒤 확인란을 체크해 저장하세요. `번호,정답` 텍스트를 직접 입력할 수도 있습니다.
5. 학생 답안 사진과 사용할 정답지를 선택하세요. 전송 사진을 확인한 뒤 채점을 시작하세요.
6. 결과에서 틀린 문제 번호만 확인하세요. 애매하거나 응답이 누락된 문제도 X로 집계합니다. 필요하면 전체 원본을 열고 번호를 선택해 정답으로 수정하세요.
7. 이력에서 결과를 검색하고 CSV로 저장하거나 복사하세요.

학생 답안 판독 요청에는 정답과 입력한 학생 식별자를 넣지 않습니다. 사진에 적힌 이름은 이미지에 포함될 수 있습니다. 결과와 원본은 기기에 저장됩니다. 연결 실패한 학생 사진은 재시작 후에도 재시도할 수 있습니다. 재시도는 사용자가 실행하며 추가 API 비용이 발생할 수 있습니다.

## API 설정

모델 ID 직접 입력란은 제공하지 않습니다. 각 Provider의 모델 API에서 목록을 조회하며, Gemini와 Claude는 다음 페이지도 조회합니다. Gemini는 `generateContent` 모델을 표시하고, 이미지 미지원이 명시된 모델은 제외합니다. OpenAI처럼 목록에서 이미지 지원 정보를 제공하지 않는 API는 반환된 모델을 표시하므로 사진 입력 가능한 모델을 선택하세요. 키 변경과 Provider 변경 시 목록과 선택을 해제하고, 조회 실패 시 기존에 저장한 설정을 유지합니다.

JSON 예시:

```json
{"provider":"gemini","model":"YOUR_VISION_MODEL_ID","api_key":"YOUR_API_KEY"}
```

`.env` 파일 또는 macOS 실행 환경 변수:

```sh
LLM_PROVIDER=gemini
LLM_MODEL=YOUR_VISION_MODEL_ID
LLM_API_KEY=YOUR_API_KEY
```

우선순위는 `--dart-define` 값, 실행 환경 변수, 보안 저장소 순입니다. 주입된 설정은 GUI에서 덮어쓰지 않습니다. `--dart-define`으로 지정한 키는 앱 바이너리에 포함될 수 있으므로 배포 APK에는 넣지 마세요. CI는 키 없이 빌드합니다. 모델 조회로 인증·모델 접근을 확인하지만 Vision 기능과 잔여 쿼터를 보장하지는 않습니다.

macOS는 별도 공유 권한이 필요 없는 Keychain을 사용합니다. Android는 `flutter_secure_storage`를 사용하고 앱 백업을 비활성화합니다. 일반 JSON 상태 파일과 CSV에는 API 키를 저장하지 않습니다.

## 확인과 빌드

```sh
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos
flutter test
flutter build apk --release
flutter build macos --debug
```

PR, main push 또는 수동 실행 시 [Flutter workflow](.github/workflows/flutter.yml)가 Android 검사·테스트·APK 빌드와 macOS 빌드를 수행합니다. Actions 실행의 **Artifacts → wordmark-android-apk**에서 APK를 다운로드하세요. 보관 기간은 14일입니다. APK는 테스트 설치용 debug 키로 서명한 release 빌드입니다. Play Store 배포용 서명은 포함하지 않습니다. CI 실행마다 서명 키가 달라질 수 있어 이전 APK와 서명이 다르면 삭제 후 설치해야 합니다. 삭제하면 로컬 데이터도 삭제됩니다.

## 범위와 제한

정답지 사진은 한 시험당 최대 20장, 전처리 후 이미지 합계 12MB까지 한 요청으로 보냅니다. 다른 시험의 정답지는 별도로 등록하세요. 문항 번호는 임의로 재번호하지 않습니다. 같은 번호·같은 정답은 하나로 합치고, 서로 다르면 확인할 때까지 `?`로 남깁니다. 사진을 추가·삭제·재배치하면 기존 확인 상태를 해제하며, 다시 추출하거나 정답 텍스트를 수정·확인한 뒤 저장하세요. 전송 실패 시 현재 화면의 사진을 유지합니다. 저장 전 사진과 텍스트는 임시 화면 상태이므로 등록 도중 앱을 종료하거나 화면을 떠나면 유지되지 않습니다.

전체 사진을 최대 긴 변 2048px JPEG로 변환해 전송합니다. 학생 원본 파일은 별도 보관합니다. 자동 원근 보정, 문항별 크롭, 빈칸 픽셀 필터, 스프라이트 패킹은 구현하지 않았습니다. 복잡한 자유 형식 사진은 전체 문맥을 유지합니다. 촬영 단계에서 수평과 선명도를 확인하세요. 토큰 절감률과 판독 정확도를 보장하지 않습니다.

실제 유료 VLM 호출과 물리 기기의 카메라·보안 저장소는 API 키와 기기로 확인해야 합니다. 자동 테스트는 모의 HTTP 응답과 로컬 파일, 모바일·데스크톱 위젯으로 판독 후 흐름을 검증합니다.

[UI 명세](docs/ui/README.md) · [UI 프로토타입](docs/ui/prototype.html) · [모듈 구조](docs/architecture.md)
