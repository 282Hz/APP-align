# 구현 및 검증 기록

- 기본 앱과 Android 안정화: [PR #1](https://github.com/282Hz/APP-align/pull/1)
- Windows native release 검증: [PR #2](https://github.com/282Hz/APP-align/pull/2)
- 자동 저장 이력 용량 제한 및 복구 보존: [PR #3](https://github.com/282Hz/APP-align/pull/3)

## 자동 검증

| 항목 | 결과 | 실행 |
| --- | --- | --- |
| Flutter 정적 분석 | 오류·경고 없음 | [최신 공통 검증](https://github.com/282Hz/APP-align/actions/runs/46502486763) |
| 단위·위젯·저장·제스처·파일 호환 테스트 | 33개 통과 | 같은 실행 |
| PPTX Open XML 스키마 | 통과 | 같은 실행 |
| Windows release AOT/native 빌드 | 실행 파일·Flutter/PDFium 런타임·data 생성 | [최신 Windows 빌드](https://github.com/282Hz/APP-align/actions/runs/46502486801) |
| UI 캡처 | 합성 데이터 22장; 저장 이력 수정 전후 이미지 동일 | 공통 검증 로그 |
| Android APK/AAB | PC 러너 배정/실행 대기; 성공을 주장하지 않음 | 저장소 Android local build 실행 기록 |

UI 검토는 SHA-256을 검증한 PNG를 직접 열어 전화 세로·가로, 라이트·다크, 좌우 손잡이, 문서·B창·마인드맵·분할·발표/대본/레이저 배치를 확인했습니다. 공통 코드 테스트를 Galaxy S펜 실기기 검증이나 Windows 앱의 수동 조작 검증으로 간주하지 않습니다.

## 로컬 실행

기존 개발 환경에서 `build_android.bat`, `build_aab.bat`, `build_windows.bat`를 사용합니다. SDK나 Android Studio를 다시 설치하지 않습니다. APK는 PC의 `C:\develop\APK\APP-align\`에만 보관하며 GitHub에 업로드하지 않습니다.

실제 Galaxy 입력 지연/압력/기울기, Android 서명 APK의 설치·실행, Windows PC 조작, Acrobat 주석 편집 및 PowerPoint 재생, 대용량 문서 RSS/장시간 부하는 별도 검증 대상입니다. 전체 사양의 남은 제한은 [FEATURE_STATUS.md](FEATURE_STATUS.md)를 기준으로 합니다.

병합된 작업 브랜치는 유지합니다. 브랜치 삭제 및 오래된 대기 실행 취소용 자동화는 자동 승인 검토에서 삭제 권한 위험으로 차단되어 추가하지 않았습니다.
