# Align Notes

**자유롭게 배치하고, 정밀하게 정렬한다.**

논문·강의노트·실험자료를 마인드맵 공간에 모으고 PDF 위에 필기하는 Flutter/Dart Android·Windows 앱입니다. 원본 파일은 보존하고 페이지, 필기, 객체, 발표 대본을 별도로 저장합니다.

현재 개발 순서는 **Android 앱 안정화 → Windows 앱 구현·검증**입니다. Android의 문서 열기, S펜·터치 입력, 자동 저장·복구와 로컬 APK 실행을 먼저 검증합니다. 기존 Windows runner와 빌드 스크립트는 후속 단계에 사용합니다.

> 개발 중인 첫 버전입니다. 기능 지원 범위와 검증하지 못한 항목은 [기능 상태](docs/FEATURE_STATUS.md)에 구분합니다. 기기 검증 전에는 중요한 원본의 유일한 보관 장소로 사용하지 마세요.

## Android 로컬 빌드 (Windows PC)

기존 Flutter·Android Studio·Visual Studio 개발 환경을 사용합니다. 설치 도구나 SDK를 자동 재설치하지 않습니다. 이 프로젝트는 **Flutter 3.50.1 / Dart 3.14 이상**을 사용합니다. 기존 SDK 버전이 낮으면 배치 파일은 오류를 표시하고 중단합니다.

| 실행할 파일 | 출력 |
| --- | --- |
| `build_android.bat` | 서명 검증 APK → `C:\develop\APK\APP-align\` |
| `build_aab.bat` | 서명 검증 AAB → 같은 폴더 |

`build_windows.bat`는 `build/windows/x64/runner/Release/align_notes.exe`와 동반 런타임을 생성합니다. 별도 `Windows native build` 검증에서 release 빌드와 Flutter·PDFium DLL, 데이터 폴더 생성을 확인했습니다. 실행 파일은 Release 폴더 전체와 함께 보관합니다. Android 우선 기능 안정화와 실제 기기에서의 Windows 조작 검증은 별도입니다.

프로젝트에는 Android·Windows 네이티브 runner가 포함됩니다. 누락된 runner만 `tool/bootstrap.dart`가 설치된 Flutter로 재생성합니다. 앱 소스, 기존 서명, SDK 설정은 덮어쓰지 않습니다. Gradle wrapper의 실행 스크립트·JAR, `local.properties`는 Flutter가 준비하는 로컬 파일입니다.

### 서명

기존 `android/key.properties`가 있으면 그대로 사용합니다. 새 APP-align 설치에서 키가 없을 때만 `tool/prepare_local_signing.ps1`이 Windows 사용자 프로필의 `%LOCALAPPDATA%\282Hz\signing\APP-align\`에 고정 키와 복원 정보를 생성합니다. 이후 빌드에서도 같은 키를 사용합니다. **이 폴더는 비공개로 백업**해야 다른 PC에서도 같은 앱을 업데이트할 수 있습니다.

PC 공통 빌드 시스템에 APP-align 서명 bundle이 이미 있으면 새 키를 만들지 않고 중단합니다. 기존 bundle을 사용하는 설정으로 복원해야 합니다. 키·비밀번호·`key.properties`는 Git에 올리지 않습니다.

`Android local build`는 소유자가 `main`에 반영한 코드만 기존 `[self-hosted, Windows, X64, app-local]` 러너에서 빌드합니다. PR 코드나 외부 포크는 이 작업을 실행하지 않습니다. APK는 GitHub Artifact·Release·Git에 업로드하지 않으며, 관리 대상 성공 APK 최신 세 개만 PC에 보관합니다. 기존 Actions 보관 정책은 유지합니다.

## 기본 조작

- 원형 `폴더 / 문서` 버튼으로 전환합니다. 길게 누르면 왼손잡이용과 오른손잡이용 중에서 고를 수 있습니다. 세로 화면은 하단 도구바, 가로 화면은 조작 손 쪽 측면 도구바를 사용합니다. 설정에서 세로 화면 도구바도 측면에 놓을 수 있습니다.
- 폴더를 누르면 하위 항목을 탐색합니다. 길게 눌렀다 떼면 메뉴가 열리고, 길게 누른 뒤 움직이면 하위 항목과 함께 이동합니다.
- `+`를 누르면 문서에서는 참고창·새 페이지·PDF 삽입·그림 삽입, 폴더에서는 새 폴더·새 파일·파일 불러오기가 열립니다. PDF는 삽입 전에 기존 페이지와 함께 배치를 확인할 수 있습니다.
- `관리`에서 페이지·목차/책갈피를 열고, `대본`에서 현재 페이지의 대본을 작성합니다. 두 창은 가장자리의 닫기 버튼이나 상단 손잡이로 닫습니다.
- 펜·형광펜·선택·지우개·도형·글자를 선택한 뒤 같은 도구를 다시 누르면 설정이 열립니다. 도구 종류별 최근 색과 굵기를 복원합니다.
- S펜·마우스로 필기하고 손가락으로 이동합니다. 손바닥 방지를 끄면 손가락 필기도 사용할 수 있습니다. 본문과 참고창에서 더블 터치한 두 번째 손가락을 아래로 끌면 확대, 위로 끌면 축소됩니다.
- 참고창은 내부 문서를 읽기 전용으로 엽니다. 제목을 끌어 이동하고 오른쪽 아래를 끌어 크기를 조절합니다. 최소화하면 그 자리에 제목줄이 남으며, 다른 문서 탭에서도 복원할 수 있습니다.
- 선택 도구는 탭으로 개별 개체를 선택하고 드래그로 영역을 선택합니다. 도형을 삽입하면 크기·회전 손잡이와 숫자 편집을 사용할 수 있습니다.
- 문서 탭을 길게 끌어 본문에 놓으면 두 문서를 표시합니다. 위·아래 쪽에 놓으면 상하, 그 밖에는 좌우 분할입니다. 경계선을 끌어 비율 변경, 두 번 누르면 분할 종료.
- 문서 관리: 페이지 다중 선택, 드래그 재배열, PDF 삽입·병합, 복제·회전·삭제, 선택 페이지를 별도 문서로 추출합니다. 추출한 문서는 공유에서 PDF로 저장할 수 있습니다.
- Figure 도구: 원본 PDF의 그림 전체를 영역 선택한 뒤 참조창으로 띄우거나 객체로 편집합니다. 본문의 `Fig. 3` 등을 길게 누르면 캡션 기반 후보를 확인할 수 있습니다. 인식이 부정확하면 직접 영역을 지정합니다.
- Figure 창을 길게 누르면 조작부가 보입니다. 탭을 다른 창에 끌면 합치고 창 밖으로 끌면 분리합니다. 합친 그림은 좌우로 넘깁니다.
- 발표: 자료를 터치하거나 ←/→·Space·PageUp/Down으로 진행합니다. Escape는 종료. 레이저 ON에서는 포인터 입력과 가장자리 화살표를 사용합니다. 대본 영역은 발표 진행 입력과 분리됩니다.

## 저장·가져오기·내보내기

- 앱 데이터는 OS의 앱 지원 디렉터리 `AlignNotes`에 저장합니다.
- `blobs/<SHA-256>`: 변경하지 않는 원본 PDF·이미지·페이지 데이터. 동일 파일과 복제 문서는 원본 blob을 공유합니다.
- `workspace.0.json`, `workspace.1.json`: 체크섬이 있는 두 세대의 manifest. 모든 페이지를 flush한 후 manifest를 교체합니다. 최신 세대가 손상되면 이전 세대를 검사합니다.
- 오래된 페이지 blob은 체크섬이 유효한 최근 두 manifest와 원본·객체·Figure 참조를 보존하면서 정리합니다. 가져온 자산은 현재 앱 실행 동안 보호하며, 손상된 복구 이력이 있으면 삭제를 중단합니다.
- 기본 자동 저장 지연은 280ms입니다. OS 중단·종료 요청 때도 저장을 요청합니다. 저장 오류는 화면에 표시합니다.
- `.align`: 전체 공간·원본·필기·Figure 참조·설정을 묶는 복원/이동 형식. 다른 공간에 가져오면 기존 데이터에 병합합니다.
- PDF: PDFium으로 원본 페이지를 조립하고 표준 Ink·Highlight·Underline·FreeText/Stamp 주석과 Outline을 추가합니다. 원본 PDF 전체를 이미지로 바꾸지 않습니다.
- PPTX: 텍스트·도형·필기는 독립 DrawingML 객체, 대본은 발표자 노트입니다. 지원되는 클릭 효과는 초기 상태와 단계별 PDF 페이지로 내보내며, 대본 TXT는 같은 순서를 사용합니다. 복잡한 트리거와 경로, 이전에 가져온 파일의 미인식 효과는 별도 검증이 필요합니다. 원본 PDF 배경은 슬라이드 이미지로 포함합니다. 서로 다른 페이지 비율은 여백을 두고 보존합니다.
- PNG/JPG: 페이지를 렌더링합니다. 여러 페이지는 ZIP입니다. Figure 참조창과 발표 대본은 페이지 이미지/PDF 본문에 포함하지 않습니다.
- OCR은 기기 안에서 수행합니다. Android는 Korean/Latin ML Kit, Windows는 설치된 OS OCR 언어를 사용합니다. 인식 결과는 검색과 텍스트 맞춤의 보조 데이터이며, 인식 실패 시 자유형 입력을 사용합니다.

## 검증

`Flutter verification`은 의존성 해결, 정적 분석, 단위·위젯·파일 호환 테스트, 화면 캡처와 Open XML 스키마 검증을 실행합니다. `Windows native build`는 별도로 Windows release를 컴파일합니다. 상속받은 비공개 전용 `Windows UI review` 작업은 유지합니다.

```sh
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter test integration_test/app_test.dart -d windows
flutter build windows --release
```

UI 테스트 캡처는 로그의 `UI_REVIEW_IMAGE` 체크섬과 `UI_REVIEW_PNG` 청크로 복원합니다. 샘플 데이터만 사용합니다. Galaxy Tab/스마트폰의 실제 압력·기울기·손바닥 입력, Android release APK/AAB, Acrobat·PowerPoint 편집 호환성 및 대용량 문서 RSS/입력 지연은 별도 실기기 검증 항목입니다. CI 성공만으로 이 항목을 검증했다고 표시하지 않습니다.

## 구조

`lib/models`: 동일한 플랫폼 공통 데이터 모델 · `services`: 저장·PDF·OCR·전송 · `features`: 마인드맵·문서·발표 · `widgets`: 공통 도구·패널 · `test`: 불변 조건·제스처·호환성·UI 캡처.

계정/동기화·Zotero·CSL·외부 발표 디스플레이는 현재 필수 사용 조건이 아닙니다. 모델의 metadata와 content-addressed blob 구조를 확장 지점으로 사용합니다. 서버나 유료 클라우드 계정은 요구하지 않습니다.
