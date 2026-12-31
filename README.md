<p align="center">
  <img src="docs/images/icon.png" width="128" alt="SsGi 아이콘">
</p>

<h1 align="center">SsGi</h1>

<p align="center">맥에서 한글 문서(HWP·HWPX)를 열고, 고치고, 저장하는 네이티브 macOS 앱</p>

<p align="center">
  <img src="docs/images/onboarding.jpg" width="720" alt="SsGi 첫 실행 화면">
</p>

## 소개

SsGi(쓰기)는 맥에서 한글 문서를 다루기 위한 SwiftUI·AppKit 앱입니다.
문서 해석·렌더링·편집·저장은 오픈소스 HWP/HWPX 엔진 [rhwp](https://github.com/edwardkim/rhwp)가 맡고,
SsGi 는 그 위에 맥다운 화면, 한글 입력, 파일 관리를 얹습니다.

목표는 [한컴독스](https://www.hancomdocs.com) 웹 한글에서 되는 편집 기능을 모두 갖추는 것입니다.
기능별 진행 상황은 [한컴독스 한글 편집 기능 대조표](docs/hancomdocs-parity.md)에 있습니다.

> 아직 초기 단계입니다. 본문과 표 칸 안의 글자 입력·기본 서식까지 되고, 표 만들기나 그림·머리말 같은 개체 편집은 아직입니다.

## 현재 기능

- **문서 열기**: HWP 3.0, HWP 5.0, HWPX. 확장자가 아니라 파일 앞부분으로 실제 형식을 판별합니다.
- **보기**: 페이지를 레티나 해상도로 그립니다. 확대·축소(핀치, ⌘+ / ⌘- / ⌘0), 폭에 맞추기(⌘9)·쪽에 맞추기(⌘8),
  한 쪽·두 쪽·세 쪽 나란히 보기, 눈금자(⌘R)·격자, 조판 부호(⇧⌘8)·문단 부호·투명 선 표시.
  렌더링과 편집은 엔진 전용 스레드에서 돌아서 큰 문서에서도 화면이 멈추지 않습니다.
- **편집**: 클릭·드래그로 커서와 선택, 글자 입력(한글 입력기 포함), 지우기, 문단 나누기,
  서식을 살린 오려 두기·복사·붙이기와 서식 없이 붙이기(⌥⇧⌘V), 모양 복사·서식 붓(⌥⌘C·⌥⌘V), 오른쪽 클릭 메뉴,
  실행 취소·다시 실행(⌘Z). 편집 중인 엔진 요청은 모아서 보내 입력이 밀리지 않게 합니다.
- **표 칸 안 편집**: 칸 안에서 입력·지우기·서식·복사·붙이기, Tab/⇧Tab 으로 칸 이동.
- **찾기·찾아 바꾸기**: ⌘F·⌥⌘F, 다음/이전(⌘G·⇧⌘G), 결과 강조, 모두 바꾸기, 쪽 번호로 찾아가기(⌥⌘G).
- **조판 부호 지우기**: 문서에 든 표·그림·각주·책갈피 등을 갈래별 개수로 보고 골라서 한 번에 지웁니다.
- **서식 도구 모음**: 글꼴, 글자 크기, 진하게·기울임·밑줄·취소선(⌘B·⌘I·⌘U·⇧⌘X), 위·아래 첨자,
  글자 색, 형광펜, 정렬 6종(양쪽·왼쪽·가운데·오른쪽·배분·나눔), 줄 간격.
- **저장**: HWP·HWPX 로 저장(파일 › 별도 저장…에서 형식 선택), PDF로 내보내기, 프린트.
- **홈 화면**: 앱을 켜면 Finder 열기 창 대신 홈 화면이 뜹니다. 최근 문서·다운로드·연결한 폴더의 문서 목록,
  이름 검색, 끌어다 놓기. 파일 › 열기…(⌘O)도 홈 화면을 엽니다.
- **첫 실행 안내**: 사용법 카드 4장. 도움말 › SsGi 사용법(⌘?)으로 다시 볼 수 있습니다.
- **Quick Look**: Finder 썸네일(첫 페이지)과 스페이스바 미리보기(PDF).
- **앱 샌드박스·Hardened Runtime**: 다운로드 폴더는 바로 읽고, 다른 폴더는 한 번 연결하면 북마크로 기억합니다.

### 알려진 한계

- 글상자·머리말·각주 안, 누름틀(필드)이나 글자처럼 놓인 그림이 든 문단은 아직 편집할 수 없습니다(엔진 네이티브 API 범위).
- 표 안의 표는 글자만 고칠 수 있고 서식은 아직입니다.
- 글자 모양은 선택한 글자에만 적용됩니다. 커서 위치에 서식을 정해 두고 이어 쓰기는 아직입니다.
- 실행 취소가 편집마다 문서 전체를 기록해서, 아주 큰 문서에서는 입력 반영이 늦을 수 있습니다.

## 요구 사항

| 항목 | 버전 |
|---|---|
| macOS | 27 이상, Apple Silicon |
| Xcode | 27 이상 |
| Rust | rustup으로 설치, 1.93.1 이상 |

Rust는 Homebrew의 `rust` 대신 `rustup` 사용을 권장합니다.

```bash
brew install rustup
echo 'export PATH="/opt/homebrew/opt/rustup/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc
rustup default stable
```

## 빌드

```bash
git clone https://github.com/Lantern111/SsGi.git
cd SsGi

# 1. rhwp 엔진 소스 받기 (+ SsGi 패치 적용)
./scripts/fetch-rhwp.sh

# 2. rhwp 네이티브 라이브러리 빌드
./scripts/build-rhwp.sh
```

1. `fetch-rhwp.sh`는 rhwp v0.9.0 중 빌드에 필요한 파일만 받습니다(약 3,200개).
   rhwp 저장소에는 작업 기록(약 5GB)과 참고 PDF·샘플 수천 개가 있어서 sparse checkout으로 걸러 냅니다.
   받은 뒤 `patches/rhwp/`의 SsGi 패치를 적용합니다.
2. `build-rhwp.sh`는 `rhwp-native-ffi`를 `native-skia` 기능으로 빌드합니다.
   결과물은 `ThirdParty/RhwpNative/`에 정적 라이브러리·헤더·모듈 맵으로 놓입니다.
   첫 빌드는 Skia 바이너리를 내려받고 LTO 최적화까지 해서 15~20분쯤 걸립니다.
3. 그다음 `SsGi.xcodeproj`를 Xcode로 열고 실행합니다.

엔진 라이브러리가 없어도 앱은 빌드됩니다. 이 경우 `canImport(CRhwpNative)`가 거짓이 되어,
문서를 열면 파일 정보만 보여 줍니다.

### rhwp 패치

| 패치 | 내용 |
|---|---|
| `0001-native-core-command.patch` | 네이티브 세션에 `coreCommand`(글자·문단 모양 적용, 실행 취소 한 단위)와 `coreQuery`(글자·문단 모양 조회) 요청 추가 |

업스트림에 반영되면 해당 패치를 지웁니다.

## 프로젝트 구조

```
SsGi/
├── SsGi/
│   ├── SsGiApp.swift        앱 진입점 (홈 창 + 문서 창)
│   ├── App/                 앱 델리게이트, 메뉴, 공유 상태
│   ├── Home/                홈 화면 (최근 문서·다운로드·연결한 폴더)
│   ├── Onboarding/          첫 실행 사용법 카드
│   ├── Document/            문서 모델, 형식 판별
│   ├── Engine/              엔진 스레드, 엔진 인터페이스, rhwp C ABI 래퍼, 서식 값 타입
│   ├── Editor/              편집 상태, 페이지 화면(AppKit), 서식 도구 모음, PDF·프린트
│   └── Views/               문서 창
├── QuickLookPreview/        Finder 스페이스바 미리보기 확장
├── QuickLookThumbnail/      Finder 썸네일 확장
├── QuickLookShared/         두 확장이 함께 쓰는 rhwp 호출
├── Config/                  Info.plist (문서 타입·Quick Look 확장)
├── patches/rhwp/            rhwp 에 더한 변경
├── scripts/                 rhwp 받기·빌드 스크립트
├── docs/                    한컴독스 기능 대조표, README 이미지
├── Design/                  앱 아이콘 원본
└── ThirdParty/              (git 제외) rhwp 소스와 빌드 결과물
```

## 앞으로 할 일

자세한 목록은 [대조표](docs/hancomdocs-parity.md)의 단계별 계획에 있습니다.

1. 서식 마무리: 글자·문단 모양 대화상자, 모양 복사, 스타일, 글머리표·문단 번호, 커서 위치 서식
2. 찾기·바꾸기·찾아가기, 표 (셀 안 편집, 만들기·편집·속성·계산식)
3. 개체: 그림, 도형, 글상자, 수식, 차트, 캡션
4. 쪽·구조: 편집 용지, 머리말·꼬리말, 쪽 번호, 쪽/단 나누기, 각주·미주, 하이퍼링크, 책갈피, 누름틀, 메모
5. 보기·검토: 쪽 윤곽, 메모 표시, 접근성, 변경 내용 추적
6. 배포: 오픈소스 라이선스 고지 화면, Developer ID 서명·공증 DMG, 앱 크기 줄이기(엔진 공유 라이브러리)

## 감사의 말과 고지

- 문서 엔진은 Edward Kim과 기여자들이 만든 [rhwp](https://github.com/edwardkim/rhwp)(MIT 라이선스)를 사용합니다.
- 페이지 렌더링에는 [rust-skia](https://github.com/rust-skia/rust-skia)를 통해 [Skia](https://skia.org)(BSD-3-Clause)를 사용합니다.
- 본 제품은 한글과컴퓨터의 한글 문서 파일(.hwp) 공개 문서를 참고하여 개발하였습니다.
- 한글, HWP, HWPX, 한컴독스는 한글과컴퓨터의 상표입니다. SsGi는 한글과컴퓨터와 관련이 없는 독립 프로젝트입니다.

## 라이선스

아직 정하지 않았습니다.
