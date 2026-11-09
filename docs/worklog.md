# 작업 메모 (편집 파트)

여러 세션에 걸쳐 이어서 작업하기 위한 메모다. 세션을 시작하면 이 파일부터 읽고, 끝낼 때 갱신한다.

## 목표

한컴독스 웹 한글의 **편집** 메뉴 기능을 SsGi 에 모두 넣는다. 기능만이 아니라 **한컴보다 쓰기 편한 화면**을 목표로 한다.
전체 기능 대조는 [hancomdocs-parity.md](hancomdocs-parity.md), 사용법·빌드는 [README](../README.md).

- 브랜치: `feature/edit-menu` (main `19eef79` 에서 시작)
- 기능 하나를 끝낼 때마다 이 브랜치에 커밋한다 (`xcschememanagement.plist` 는 커밋하지 않는다).
- 사용자 요청: 끝나면 `main` 에 fast-forward 로 합쳐서 GitHub(`origin`) 에 푸시한다.

## 할 일 (위에서부터)

| # | 기능 | 상태 | 메모 |
|---|---|---|---|
| 1 | 찾기·찾아 바꾸기 (⌘F, ⌥⌘F) | 완료 | 찾기 막대, 결과 강조(노랑·현재 주황), 다음/이전(⌘G/⇧⌘G), 하나 바꾸기(다음으로 이동), 모두 바꾸기(실행 취소 한 번). 표·글상자 안 결과는 개수·모두 바꾸기에만 포함, 이동은 아직 |
| 2 | 찾아가기 + 상태 표시줄 | 할 일 | 쪽 번호로 이동(⌥G), 아래쪽 상태 표시줄(현재 쪽/전체, 글자 수, 배율) |
| 3 | 모양 복사 | 할 일 | 서식 복사(⌥⌘C)·붙이기(⌥⌘V), 도구 모음 붓 버튼 |
| 4 | 서식 유지 복사·붙이기 | 할 일 | 엔진 copySelection 의 html 을 함께 클립보드에, 붙이기는 HTML 우선, "서식 없이 붙이기"(⌥⇧⌘V) |
| 5 | 오른쪽 클릭 메뉴 | 할 일 | 오려 두기·복사·붙이기·모두 선택·글자 모양·문단 정렬 |
| 6 | 표 셀 안 편집 | 할 일 | 네이티브 편집기가 표가 든 문단을 거부함 → rhwp 패치 확장 필요 |
| 7 | 조판 부호 지우기 | 할 일 | 엔진 지원 확인부터 |

## 개발 메모

- 엔진 호출은 모두 `EngineThread` → `EditingSession.perform(EditIntent)` 를 거친다. 새 편집은 `EditIntent` 케이스 + `DocumentSession` 메서드 + `RhwpSession` 구현 순서로 추가한다.
- rhwp 에 없는 네이티브 기능은 `ThirdParty/rhwp` 를 고친 뒤 `patches/rhwp/000N-*.patch` 로 저장한다 (`git -C ThirdParty/rhwp diff`).
  rhwp 엔진 재빌드는 `./scripts/build-rhwp.sh` (LTO 라 13~20분, 백그라운드로 돌린다).
- 앱 빌드: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme SsGi -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" build`
  (엔진 라이브러리를 바꾼 뒤에는 `clean build`). 테스트 앱은 `build/SsGi.app` 에 복사해 둔다.
- 시험 문서: `https://raw.githubusercontent.com/edwardkim/rhwp/v0.9.0/samples/` 의 `exam_kor.hwp`(편집 빠름), `form-01.hwp`, `SO-SUEOP.hwpx`(편집 느림).
- 편집이 되는 범위: 의미 컨트롤이 없는 본문 문단. 표 셀·글상자·머리말·누름틀 문단은 엔진이 거부한다.

## 진행 기록

- 2026-11-10 01:55 — 0단계(엔진 명령 통로)·서식 도구 모음까지 main 에 푸시(`19eef79`). 편집 파트 시작.
- 2026-11-10 02:45 — 1번 찾기·찾아 바꾸기 완료. rhwp 패치 0001 에 `searchAll` 조회와 `replaceAll` 명령 추가(누적 패치).
  앱에서 34개 찾기 → 하나 바꾸기 → 모두 바꾸기(33개) → 실행 취소까지 확인.
  알려진 점: 찾기 칸에 초점이 있을 때 ⌘Z 는 칸의 입력을 되돌린다(macOS 기본 동작). 문서를 누른 뒤 ⌘Z.
  다음 세션은 2번(찾아가기 + 상태 표시줄)부터. 5시간 한도 소진으로 05:35 예약 세션이 이어받는다.
