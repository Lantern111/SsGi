<p align="center">
  <img src="docs/images/icon.png" width="128" alt="SsGi 아이콘">
</p>

<h1 align="center">SsGi</h1>

<p align="center">맥에서 한글 문서(HWP·HWPX)를 바로 열어 보고 저장하는 네이티브 macOS 앱</p>

<p align="center">
  <img src="docs/images/onboarding.jpg" width="720" alt="SsGi 첫 실행 화면">
</p>

## 소개

SsGi(쓰기)는 맥에서 한글 문서를 다루기 위한 SwiftUI 앱입니다.
문서 해석·렌더링·저장은 오픈소스 HWP/HWPX 엔진 [rhwp](https://github.com/edwardkim/rhwp)가 맡고,
SsGi는 그 위에 맥다운 화면과 파일 관리를 얹습니다.

> 아직 초기 단계입니다. 지금은 문서 **보기와 저장**까지 되고, **편집은 아직 지원하지 않습니다.**

## 현재 기능

- **문서 열기**: HWP 3.0, HWP 5.0, HWPX
  - 확장자가 아니라 파일 앞부분으로 실제 형식을 판별합니다.
- **페이지 보기**: Skia로 그린 페이지를 레티나 해상도로 이어서 보여 줍니다.
- **저장**: 파일 › 별도 저장…에서 HWPX나 HWP를 고를 수 있습니다.
  - 엔진은 저장할 때 빠지는 요소를 ContentLossReport로 알려 주지만, 아직 앱 화면에는 보여 주지 않습니다.
- **홈 화면**: 앱을 켜면 Finder 열기 창 대신 홈 화면이 뜹니다.
  - 최근 문서, 다운로드 폴더, 연결한 폴더의 HWP·HWPX를 목록으로 보여 줍니다.
  - 정렬, 이름 검색, 두 번 클릭으로 열기를 지원합니다.
  - 문서를 끌어다 놓으면 열리고, 폴더를 끌어다 놓으면 연결됩니다.
  - 파일 › 열기…(⌘O)도 홈 화면을 엽니다.
- **첫 실행 안내**: 사용법 카드 4장이 뜹니다. 도움말 › SsGi 사용법(⌘?)으로 다시 볼 수 있습니다.
- **앱 샌드박스**: 다운로드 폴더는 바로 읽습니다. 다른 폴더는 사용자가 한 번 연결하면 security-scoped 북마크로 기억합니다.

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

# 1. rhwp 엔진 소스 받기
./scripts/fetch-rhwp.sh

# 2. rhwp 네이티브 라이브러리 빌드
./scripts/build-rhwp.sh
```

1. `fetch-rhwp.sh`는 rhwp v0.9.0 중 빌드에 필요한 파일만 받습니다(약 3,200개).
   rhwp 저장소에는 작업 기록(약 5GB)과 참고 PDF·샘플 수천 개가 있어서 sparse checkout으로 걸러 냅니다.
2. `build-rhwp.sh`는 `rhwp-native-ffi`를 `native-skia` 기능으로 빌드합니다.
   결과물은 `ThirdParty/RhwpNative/`에 정적 라이브러리·헤더·모듈 맵으로 놓입니다.
   첫 빌드는 Skia 바이너리를 내려받고 LTO 최적화까지 해서 15~20분쯤 걸립니다.
3. 그다음 `SsGi.xcodeproj`를 Xcode로 열고 실행합니다.

엔진 라이브러리가 없어도 앱은 빌드됩니다. 이 경우 `canImport(CRhwpNative)`가 거짓이 되어,
문서를 열면 파일 정보만 보여 줍니다.

## 프로젝트 구조

```
SsGi/
├── SsGi/
│   ├── SsGiApp.swift      앱 진입점 (홈 창 + 문서 창)
│   ├── App/               앱 델리게이트, 메뉴, 공유 상태
│   ├── Home/              홈 화면 (최근 문서·다운로드·연결한 폴더)
│   ├── Onboarding/        첫 실행 사용법 카드
│   ├── Document/          문서 모델, 형식 판별
│   ├── Engine/            문서 엔진 인터페이스와 rhwp C ABI 래퍼
│   └── Views/             문서 창 (페이지 보기)
├── Config/Info.plist      HWP·HWPX 문서 타입 선언
├── scripts/               rhwp 받기·빌드 스크립트
├── Design/                앱 아이콘 원본
├── docs/images/           README 이미지
└── ThirdParty/            (git 제외) rhwp 소스와 빌드 결과물
```

## 앞으로 할 일

- [ ] 확대·축소, 폭에 맞추기 (폭이 넓은 문서가 창 밖으로 잘리는 문제)
- [ ] 백그라운드 렌더링 (큰 문서에서 화면이 멈추지 않게)
- [ ] 편집: 커서, 한글 입력(IME), 실행 취소
- [ ] PDF 내보내기, 인쇄
- [ ] Finder Quick Look 미리보기
- [ ] Intel 맥 지원 (x86_64 빌드)

## 감사의 말과 고지

- 문서 엔진은 Edward Kim과 기여자들이 만든 [rhwp](https://github.com/edwardkim/rhwp)(MIT 라이선스)를 사용합니다.
- 페이지 렌더링에는 [rust-skia](https://github.com/rust-skia/rust-skia)를 통해 [Skia](https://skia.org)(BSD-3-Clause)를 사용합니다.
- 본 제품은 한글과컴퓨터의 한글 문서 파일(.hwp) 공개 문서를 참고하여 개발하였습니다.
- 한글, HWP, HWPX는 한글과컴퓨터의 상표입니다. SsGi는 한글과컴퓨터와 관련이 없는 독립 프로젝트입니다.

## 라이선스

아직 정하지 않았습니다.
