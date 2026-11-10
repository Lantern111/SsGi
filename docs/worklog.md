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
| 2 | 찾아가기 + 상태 표시줄 | 완료 | 아래쪽 상태 표시줄(지금 쪽/전체, 선택 글자 수, 서식 붓 상태, 배율). 쪽 번호를 누르거나 ⌥⌘G 로 찾아가기 팝오버(첫 쪽·끝 쪽·이동) |
| 3 | 모양 복사 | 완료 | 모양 복사(⌥⌘C)·붙이기(⌥⌘V), 도구 모음 서식 붓(켜고 드래그하면 칠하고 꺼짐). 글자+문단 모양을 ⌘Z 한 번에 되돌림 |
| 4 | 서식 유지 복사·붙이기 | 완료 | 복사·오려 두기 때 HTML 도 클립보드에 올림, 붙이기는 HTML 우선(실패하면 글자만), 서식 없이 붙이기(⌥⇧⌘V) |
| 5 | 오른쪽 클릭 메뉴 | 완료 | 오려 두기·복사·붙이기·서식 없이 붙이기·모두 선택·진하게/기울임/밑줄·문단 정렬·줄 간격·모양 복사/붙이기·찾기. 선택 밖을 누르면 커서부터 옮김 |
| 6 | 표 셀 안 편집 | 완료(앱 일부 확인) | rhwp 패치로 편집기가 '본문 또는 표 한 칸' 안의 선택을 받음. 칸 안 글자 넣기·지우기·Enter·한글 조합·복사/붙이기(HTML)·서식(바깥 표)·모두 선택(=칸 전체)·Tab/⇧Tab 칸 이동·HWP 저장. 찾기 결과도 표 칸이면 이동 가능. 중첩 표 칸은 글자 편집만(서식은 거절) |
| 7 | 조판 부호 지우기 | 구현함, 시험 전 | 편집 › 조판 부호 지우기… 창: 본문의 조판 부호를 갈래별 개수로 보여 주고 고른 갈래를 한 번에 지움(실행 취소 한 번). 엔진 `controlSummary` 조회·`deleteControls` 명령 |

## 개발 메모

- 엔진 호출은 모두 `EngineThread` → `EditingSession.perform(EditIntent)` 를 거친다. 새 편집은 `EditIntent` 케이스 + `DocumentSession` 메서드 + `RhwpSession` 구현 순서로 추가한다.
- rhwp 에 없는 네이티브 기능은 `ThirdParty/rhwp` 를 고친 뒤 `patches/rhwp/000N-*.patch` 로 저장한다 (`git -C ThirdParty/rhwp diff`).
  rhwp 엔진 재빌드는 `./scripts/build-rhwp.sh` (LTO 라 13~20분, 백그라운드로 돌린다).
- 앱 빌드: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme SsGi -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" build`
  (엔진 라이브러리를 바꾼 뒤에는 `clean build`). 테스트 앱은 `build/SsGi.app` 에 복사해 둔다.
- 시험 문서: `https://raw.githubusercontent.com/edwardkim/rhwp/v0.9.0/samples/` 의 `exam_kor.hwp`(편집 빠름), `form-01.hwp`, `SO-SUEOP.hwpx`(편집 느림).
- 편집이 되는 범위: 의미 컨트롤이 없는 본문 문단과 표 칸 안 문단. 글상자·머리말·누름틀·인라인 개체가 든 문단은 엔진이 거부한다(앱은 이유를 안내).
- rhwp 패치는 `patches/rhwp/0001-native-core-command.patch` 하나에 누적한다(엔진 명령 통로 + 찾기/바꾸기 + 표 칸 편집 + 조판 부호).
  다시 만들 때: `git -C ThirdParty/rhwp add -N src/native_host/core_command.rs && git -C ThirdParty/rhwp diff > patches/rhwp/0001-native-core-command.patch && git -C ThirdParty/rhwp reset -q src/native_host/core_command.rs`
- 엔진 시험 프로그램: `tools/engine-probes/run.sh cellprobe <문서> [찾을 글자]` (표 칸 편집), `clipprobe`(서식 유지 붙이기), `layoutprobe <문서> [갈래,…]`(조판 부호).
  시험 문서는 `exam_kor.hwp`(표 칸 84개), `SO-SUEOP.hwpx` — rhwp v0.9.0 samples 에서 받는다.
- 앱을 백그라운드로 자동 조작할 때: 문서 창이 여러 개면 메뉴 명령이 다른 창으로 간다. 시험 문서 창 하나만 남기고 한다.

## 진행 기록

- 2026-11-10 01:55 — 0단계(엔진 명령 통로)·서식 도구 모음까지 main 에 푸시(`19eef79`). 편집 파트 시작.
- 2026-11-10 02:45 — 1번 찾기·찾아 바꾸기 완료. rhwp 패치 0001 에 `searchAll` 조회와 `replaceAll` 명령 추가(누적 패치).
  앱에서 34개 찾기 → 하나 바꾸기 → 모두 바꾸기(33개) → 실행 취소까지 확인.
  알려진 점: 찾기 칸에 초점이 있을 때 ⌘Z 는 칸의 입력을 되돌린다(macOS 기본 동작). 문서를 누른 뒤 ⌘Z.
  다음 세션은 2번(찾아가기 + 상태 표시줄)부터. 5시간 한도 소진으로 05:35 예약 세션이 이어받는다.
- 2026-11-10 10:50 — 2~5번 완료. 확인한 것:
  상태 표시줄 "1 / 20쪽"·"6자 선택"·"폭 맞춤", 찾아가기 팝오버로 끝 쪽(20쪽)·5쪽 이동,
  서식 붓으로 진하게 칠하기 → 실행 취소 한 번에 되돌아감(글자+문단 두 기록을 함께 되돌리도록 고침),
  서식 유지 복사·붙이기는 앱 엔진 코드로 만든 시험 프로그램에서 확인(HTML 에 굵게·빨강이 담기고,
  붙인 글자가 굵게·빨강, 서식 없이 붙이면 굵지 않음, 실행 취소 두 번에 원래대로).
  확인 못 한 것: 오른쪽 클릭 메뉴·⌘C/⌘V 실제 키 입력(백그라운드 자동화로는 클립보드·문맥 메뉴를 못 씀).
- 2026-11-10 11:30 — 6번(표 칸 편집) 구현·확인, 7번(조판 부호 지우기) 구현. 사용량이 모자라 나머지는 예약 세션으로 넘긴다.
  확인한 것: `cellprobe` 가 exam_kor.hwp(바깥 표)·SO-SUEOP.hwpx 에서 모두 통과(칸 누르기, 글자 넣기, 진하게·가운데 정렬,
  복사 HTML, Enter/Backspace, →, 모두 선택=칸 전체, 한글 조합, 여러 줄·HTML 붙이기, 마지막 칸 Tab 거절, HWP 저장, 실행 취소 8번으로 원래대로).
  앱에서: 5쪽 <보기> 칸을 눌러 상태 표시줄 "표 칸 안 · Tab 다음 칸", 글자 입력, 드래그 선택 "19자 선택", 진하게 적용.
  아직 안 한 것 (다음 세션):
  1. 7번 시험: `scripts/build-rhwp.sh` 로 만든 엔진(조판 부호 포함)으로 `tools/engine-probes/run.sh layoutprobe <문서>` 실행,
     앱에서 편집 › 조판 부호 지우기… 창 확인(개수 표시, 고르기, 지우기, ⌘Z).
  2. 앱에서 표 칸 Tab/⇧Tab 이동 확인(키보드 초점이 문서에 있을 때). 마지막·첫 칸에서는 지금 경고음만 남 → "마지막 칸이에요" 안내로 바꾸기.
  3. 앞서 창이 여러 개일 때 칸을 누르면 "글상자·머리말 안은…" 안내가 한 번 떴다. 창 하나에서는 재현 안 됨. 다시 보이면
     `log show --last 5m --predicate 'subsystem == "com.lantern111.ssgi"' | grep "편집 실패"` 로 원인 확인.
  4. 문서(README·대조표) 정리 → `main` fast-forward → `git push origin main`.
