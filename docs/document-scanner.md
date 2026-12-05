# Android 문서 촬영

학생 답안과 정답지의 카메라 버튼은 ML Kit 문서 스캐너를 엽니다. 스캐너에서 여러 장을 촬영하고 완료하면 사진을 한 번에 추가합니다.

- JPEG, base 모드, 갤러리 가져오기 끄기를 사용합니다. 필기와 채점 표시를 바꿀 수 있는 필터와 정리 기능은 사용하지 않습니다.
- 남은 장수를 pageLimit으로 전달합니다. 학생은 최대 10장, 정답지는 최대 20장입니다. 정답지의 12MB 합계 검사도 유지합니다.
- Play 서비스 또는 모듈 다운로드 오류가 발생하면 기존 카메라와 추가 촬영 다이얼로그로 전환합니다. 취소하면 사진을 추가하거나 카메라를 다시 열지 않습니다.
- macOS는 파일 선택을 유지합니다. CAMERA 권한을 추가하지 않습니다.
- 스캔 사진은 이미 잘린 결과를 original로 보관하고 uncropped는 비워 둡니다. scanned 출처는 draft 저장과 복원에 포함됩니다.
- 전체 자동 자르기는 스캔 사진을 제외합니다. 직접 자르기와 자르기 취소는 계속 사용할 수 있습니다.

DocumentPhotoScanner는 두 화면의 scanner 인자로 주입합니다. 테스트는 가짜 스캐너와 photoPicker를 사용합니다. 네이티브 채널 테스트는 옵션과 플러그인의 취소 오류 메시지를 확인합니다.

패키지는 google_mlkit_document_scanner 0.7.2를 사용합니다. 패키지의 Android minSdk 21 요구 사항은 Flutter 3.50.1 기본값 24가 충족하며, R8 Full Mode에서 `CommonComponentRegistrar` 기본 생성자가 제거되지 않도록 `android/app/proguard-rules.pro`에 `ComponentRegistrar` 보존 규칙을 추가하고 `AndroidManifest.xml`의 `<queries>`에 `com.google.android.gms.mlkit.ACTION_SCAN_DOCUMENT`를 선언했습니다.

실제 Android 기기의 연속 촬영, Play 서비스 모듈 다운로드, 기기별 취소 동작은 확인하지 않았습니다.
