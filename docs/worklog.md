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
| 6 | 표 셀 안 편집 | 완료 | rhwp 패치로 편집기가 '본문 또는 표 한 칸' 안의 선택을 받음. 칸 안 글자 넣기·지우기·Enter·한글 조합·복사/붙이기(HTML)·서식(바깥 표)·모두 선택(=칸 전체)·Tab/⇧Tab 칸 이동·HWP 저장. 찾기 결과도 표 칸이면 이동 가능. 중첩 표 칸은 글자 편집만(서식은 거절) |
| 7 | 조판 부호 지우기 | 완료 | 편집 › 조판 부호 지우기… 창: 본문의 조판 부호 17갈래를 개수와 함께 보여 주고 고른 갈래를 한 번에 지움(실행 취소 한 번, 내용째 지워지는 갈래는 주황 경고). 엔진 `controlSummary` 조회·`deleteControls` 명령. 미주 223개도 0.05초 |

## 보기 메뉴 (브랜치 `feature/view-menu`)

| 기능 | 상태 | 메모 |
|---|---|---|
| 쪽에 맞추기 (⌘8) | 완료 | `ZoomMode` (custom·fitWidth·fitPage). 맞춤이면 창 크기를 바꿀 때 다시 맞춤 |
| 쪽 모양 한·두·세 쪽 | 완료 | `PagesView.layoutPages` 가 줄 단위로 놓음. 상태 표시줄 쪽 번호는 고른 쪽을 따라감 |
| 눈금자 (⌘R) | 완료 | `RulerView`. 엔진 `pageInfo` 조회로 여백·단 위치를 받음. 보기 전용 |
| 격자 | 완료 | 앱이 그림 (5mm) |
| 조판 부호(⇧⌘8)·문단 부호·투명 선 | 완료 | 엔진 `setViewOptions` 요청. 글자 사이에 그려져 위치가 밀리므로 켜고 끌 때 커서·선택을 다시 읽음 |
| 쪽 윤곽, 메모 표시 | 할 일 | |

눈금자·격자·부호 설정은 `UserDefaults` 에 저장되어 다음에 여는 문서에도 이어진다. 쪽 모양·배율은 창마다 따로다.

## 표 만들기·편집 (브랜치 `feature/table`)

용어는 한컴 한글을 따른다: 가로 한 줄은 **줄**, 세로 한 줄은 **칸**, 하나하나는 **셀**.

| 기능 | 상태 | 메모 |
|---|---|---|
| 표 넣기 (⌃⌘T) | 완료 | 창 도구 막대의 표 단추 → 격자(`TableSizePicker`)에서 고르거나 줄·칸 수 입력. 본문에만 |
| 셀 블록 | 완료 | `EditingSession.cellBlock`. 끌기·⇧클릭·⇧화살표·F5(셀→표 전체)·Esc. 합친 셀이 걸치면 넓어짐(엔진과 같은 규칙: `TableInfo.block`) |
| 줄·칸 추가·지우기, 합치기·나누기, 같게 | 완료 | 표 메뉴·오른쪽 클릭·표 도구 막대가 `TableCommands` 목록 하나를 같이 쓴다 |
| 배경·테두리·세로 맞춤 | 완료 | 바깥/안쪽/한쪽 선을 가려 셀마다 네 변으로 옮긴다 (`border_changes`) |
| 크기 | 완료 | `TableBorderDrag`: 경계선 4pt 안을 잡아 끌기. 커서가 든 표에서만 |
| 계산식 | 완료 | 블록이면 마지막 빈 셀에 범위 식(`=SUM(A1:A3)`), 셀 하나면 `=SUM(LEFT)`·`=SUM(ABOVE)`. 숫자가 있는 셀은 덮어쓰지 않음 |
| 복사·붙이기 | 완료 | 블록은 탭 구분 글 + HTML 표로. HTML 표의 줄 수와 글의 줄 수가 같으면 표로 붙임 |
| 표 도구 막대 | 완료 | `TableToolbar`. 표 오른쪽 여백(자리가 없으면 왼쪽)에 붙음. 표 메뉴에서 끌 수 있음 |
| 표/셀 속성, 대각선·그러데이션, 셀 안의 표 | 할 일 | 엔진 함수는 있음 (`set_table_properties`, `set_cell_properties_native`, `create_table_in_cell_by_path_native`) |

엔진 쪽은 `src/native_host/table_command.rs`(명령 `Table`, 조회 `TableInfo`·`TableGeometry`·`CellTexts`)에 모았다.

같이 고친 것:
- 실행 취소가 16번까지였고 한글은 한 글자가 한 번이었다 → 이어서 친 글자는 낱말 단위로 묶고(`mergeLastEdits`), 이웃한 단계가
  스냅샷을 나눠 쓰게 해서 48번으로 늘림(아주 긴 문서는 메모리 때문에 16번까지 줄어듦). 더 없으면 안내.
- 여러 문단·셀의 모양을 바꿀 때 문단마다 쪽 나누기를 하던 것 → 한 번만. 셀 691개 표의 배경 4.5초 → 1.2초.
- 붙이기가 256문단까지였다 → 10,000문단. 1,500줄 0.2초.
- 한글 조합 중에 다른 곳을 누르거나 메뉴를 쓰면 입력기의 조합이 남던 것 → 확정하고 입력기에도 알림(`PagesView.finishComposition`).
- 창이 좁으면 서식 도구 모음 양쪽이 잘리던 것 → 정렬을 메뉴로 접음.

## 개발 메모

- 엔진 호출은 모두 `EngineThread` → `EditingSession.perform(EditIntent)` 를 거친다. 새 편집은 `EditIntent` 케이스 + `DocumentSession` 메서드 + `RhwpSession` 구현 순서로 추가한다.
- rhwp 에 없는 네이티브 기능은 `ThirdParty/rhwp` 를 고친 뒤 `patches/rhwp/000N-*.patch` 로 저장한다 (`git -C ThirdParty/rhwp diff`).
  rhwp 엔진 재빌드는 `./scripts/build-rhwp.sh` (LTO 라 13~20분, 백그라운드로 돌린다).
- 앱 빌드: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme SsGi -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" build`
  (엔진 라이브러리를 바꾼 뒤에는 `clean build`). 테스트 앱은 `build/SsGi.app` 에 복사해 둔다.
- 엔진을 고치며 시험할 때는 `RHWP_PROFILE=release-test ./scripts/build-rhwp.sh` (LTO 없음, 처음 5분·다음부터 1~3분). 배포용은 기본값(release, 약 15분)으로 만든다.
- 오래 쉬었다가 돌아와 빌드가 멈춘 듯 느리면 iCloud 가 `~/Documents` 의 파일을 내려보낸 것이다(컴파일러가 파일을 하나씩 다시 받는다). 먼저 한꺼번에 받는다:
  `find ThirdParty SsGi -type f -flags +dataless -print0 | xargs -0 -P 24 -n 4 cat > /dev/null`
- 따로 받지 않아도 되는 시험 문서: `ThirdParty/rhwp/samples/hwpx/aift.hwpx`(74쪽, 표 많음), `ThirdParty/rhwp/template/111111.hwp`.
- 시험 문서: `https://raw.githubusercontent.com/edwardkim/rhwp/v0.9.0/samples/` 의 `exam_kor.hwp`(편집 빠름), `form-01.hwp`, `SO-SUEOP.hwpx`(편집 느림).
- 편집이 되는 범위: 의미 컨트롤이 없는 본문 문단과 표 칸 안 문단. 글상자·머리말·누름틀·인라인 개체가 든 문단은 엔진이 거부한다(앱은 이유를 안내).
- rhwp 패치는 `patches/rhwp/0001-native-core-command.patch` 하나에 누적한다(엔진 명령 통로 + 찾기/바꾸기 + 표 칸 편집 + 조판 부호).
  새 파일(`core_command.rs`, `table_command.rs`)은 `git add -N` 한 뒤에 뽑는다:
  `git -C ThirdParty/rhwp add -N src/native_host/{core_command,table_command}.rs && git -C ThirdParty/rhwp diff > patches/rhwp/0001-native-core-command.patch && git -C ThirdParty/rhwp reset -q src/native_host/{core_command,table_command}.rs`
- 엔진 시험 프로그램: `tools/engine-probes/run.sh cellprobe <문서> [찾을 글자]` (표 셀 안 편집), `clipprobe`(서식 유지 붙이기), `layoutprobe <문서> [갈래,…]`(조판 부호),
  `tableprobe`(새 문서에서 표 기능 전부) · `tableprobe <문서> - 1 <n>`(문서의 n 번째 표에 명령마다 실행하고 되돌리기), `undoprobe [단계] [시드]`(무작위로 섞은 실행 취소).
  큰 문서는 표마다 나눠 동시에 돌린다. 다른 라이브러리로 시험할 때는 `RHWP_NATIVE=<폴더>`.
- 화면 시험 프로그램: `tools/ui-probe/run.sh <그림 폴더> [edit|clipboard|panels|문서…]`. 문서 창을 화면 밖에 띄워 실제 마우스·키 이벤트를 보내고
  그림을 남긴다. 화면이 잠겨 있어도 되고 사용자의 클립보드·설정을 건드리지 않는다. `UIPROBE_DARK=1` 이면 어두운 모드.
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
- 2026-11-10 17:20 — 예약 세션이 첫 명령에서 권한 확인을 기다리며 멈춰서, 원래 세션에서 이어서 마무리.
  7번 시험: `layoutprobe` 가 exam_kor.hwp·SO-SUEOP.hwpx 에서 모두 통과(고른 갈래만 사라짐, 실행 취소·다시 실행, HWP·HWPX 저장 후 다시 열기).
  처음 구현은 컨트롤을 하나씩 지우며 매번 구역 전체를 조판·쪽 나누기 해서 미주 223개에 59초 → 문단별로 한꺼번에 빼고
  구역마다 한 번 조판, 쪽 나누기는 마지막에 한 번(batch 모드)으로 바꿔 0.04초. 표·그림·도형 74개는 0.27초.
  앱에서: 조판 부호 지우기 창(개수 표시, "4개 지우기", 다시 열면 사라짐, 편집 › 실행 취소로 돌아옴, 표 고르면 주황 경고),
  표 칸 Tab(마지막 칸 "마지막 칸이에요") · ⇧Tab(칸 이동, 첫 칸 "첫 칸이에요").
  고친 것: 쪽 위아래·쪽 사이 빈 곳을 누르면 무시(머리말 영역으로 들어가 "고칠 수 없어요"가 뜨던 것).
  편집 실패는 `DocumentEditor` 가 시스템 기록에 편집 종류와 엔진 오류만 남긴다(입력 글자는 남기지 않음).
  알아 둘 것: 컴퓨터 사용 도구의 백그라운드 클릭은 실제 클릭 전에 창 원점 쪽으로 클릭을 하나 더 보내서 안내가 뜰 수 있다(실제 마우스는 해당 없음).
- 2026-12-31 13:00 — 보기 메뉴(`feature/view-menu`): 쪽에 맞추기, 한·두·세 쪽 보기, 눈금자, 격자, 조판 부호·문단 부호·투명 선.
  엔진 확인(`viewprobe`, aift.hwpx 5·12쪽과 111111.hwp): 여백 정보와 실제 커서 위치가 맞음, 표시를 켜면 화면만 바뀌고
  끄면 픽셀까지 원래대로, 켜 둔 채 저장해도 HWP·HWPX 파일이 똑같음. `cellprobe` 111111.hwp 모두 통과.
  앱 확인: 두 쪽·세 쪽·쪽 맞춤·100% 전환(보던 쪽 유지), 오른쪽 쪽을 누르면 상태 표시줄 "2 / 74쪽", 눈금자 0 = 본문 시작,
  설정이 다음 실행에 이어짐.
  고친 것:
  - 문단 부호·빈칸 표시가 빈 상자로 나옴 → 엔진이 macOS 에 없는 DejaVu Sans 를 찾던 것. 글리프가 있는 글꼴(Menlo)을 고르게 패치.
  - 문서를 열고 아무 데도 안 누른 채 조판 부호 지우기·모두 바꾸기를 하면, 첫 줄에 표가 글자처럼 든 문서에서 실패하면서
    "지웠어요" 안내는 떴음 → 커서를 둘 수 있는 첫 자리를 찾아 시작하고, 안내는 끝난 뒤에만 띄움 (`startprobe` 가 회귀 시험).
  - 안내 문구가 도구 모음에서 잘림 → 문서 아래쪽 알림(`NoticeToast`)으로 옮김.
  - 엔진의 C 의존성이 이 맥 버전(27.3)용으로 빌드되던 것 → `MACOSX_DEPLOYMENT_TARGET=27.0` 고정 (배포 때 필요).
  알려진 점: 탭 문자가 든 문단에는 서식(HTML) 붙이기를 엔진이 거절해서 글자만 붙는다.
