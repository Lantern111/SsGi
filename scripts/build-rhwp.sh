#!/bin/zsh
# rhwp 네이티브 라이브러리(rhwp-native-ffi)를 맥용 정적 라이브러리로 빌드해서
# ThirdParty/RhwpNative 에 헤더·모듈 맵과 함께 놓는다.
#
# Xcode 는 SWIFT_INCLUDE_PATHS / LIBRARY_SEARCH_PATHS 로 이 폴더를 본다.
# 폴더가 없으면 `canImport(CRhwpNative)` 가 거짓이 되어 엔진 없이 빌드된다.
set -euo pipefail

ROOT="${0:A:h:h}"
# 새 버전에 패치를 합치는 중이면 (scripts/merge-rhwp.sh) 그 작업 폴더와 시험용 엔진을 놓을 폴더를 적는다.
RHWP="${RHWP_SRC:-$ROOT/ThirdParty/rhwp}"
OUT="${RHWP_OUT:-$ROOT/ThirdParty/RhwpNative}"
# 개발 중에는 RHWP_PROFILE=release-test 가 훨씬 빠르다 (LTO 없음, 1~5분). 배포용은 기본값(release, 약 15분).
PROFILE="${RHWP_PROFILE:-release}"
TARGETS=(${=RHWP_TARGETS:-aarch64-apple-darwin})
# 페이지 렌더링(Render 요청)과 PDF 내보내기는 Skia 가 있어야 동작한다.
# skia-safe 가 빌드 중에 미리 빌드된 Skia 바이너리를 GitHub 에서 받는다.
FEATURES="${RHWP_FEATURES:-native-skia}"

export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
export CARGO_TARGET_DIR="$ROOT/build/rhwp-target"
# C 로 된 의존성(ring 등)이 이 맥의 macOS 버전이 아니라 앱의 최소 버전에 맞춰 빌드되게 한다.
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-27.0}"

if [[ ! -f "$RHWP/bindings/Native/Cargo.toml" ]]; then
    echo "rhwp 소스가 없어요. 먼저 scripts/fetch-rhwp.sh 를 실행하세요." >&2
    exit 1
fi

libs=()
for target in $TARGETS; do
    rustup target add "$target" >/dev/null
    cargo build --locked --profile "$PROFILE" \
        --manifest-path "$RHWP/bindings/Native/Cargo.toml" \
        --features "$FEATURES" \
        --target "$target"
    libs+=("$CARGO_TARGET_DIR/$target/$PROFILE/librhwp_native_ffi.a")
done

mkdir -p "$OUT/include" "$OUT/lib"
lipo -create $libs -output "$OUT/lib/librhwp_native_ffi.a"
cp "$RHWP/bindings/swift/Sources/CRhwpNative/rhwp_native_ffi.h" "$OUT/include/"
cp "$RHWP/LICENSE" "$OUT/LICENSE-rhwp"

# Skia(C++)가 libc++ 와 CoreGraphics·CoreText 를 쓴다.
cat > "$OUT/include/module.modulemap" <<'EOF'
module CRhwpNative {
    header "rhwp_native_ffi.h"
    link "rhwp_native_ffi"
    link "c++"
    link framework "CoreFoundation"
    link framework "CoreGraphics"
    link framework "CoreText"
    export *
}
EOF

echo "RhwpNative → $OUT ($(lipo -archs "$OUT/lib/librhwp_native_ffi.a"))"
