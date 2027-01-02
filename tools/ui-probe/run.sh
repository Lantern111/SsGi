#!/bin/zsh
# 앱의 화면 코드(SsGi 폴더 전체)를 화면 밖 창에 띄워 마우스·키 입력을 넣고, 결과를 확인하고 그림으로 남긴다.
# 화면이 잠겨 있거나 다른 일을 하는 중에도 돌릴 수 있다. 갈래마다 따로 띄워 동시에 돌린다.
# 사용법: tools/ui-probe/run.sh <그림을 남길 폴더> [edit | keys | clipboard | saving | panels | shape | list | style | 문서 경로]…   (갈래를 안 주면 문서 말고 전부)
set -euo pipefail
ROOT="${0:A:h:h:h}"
NATIVE="${RHWP_NATIVE:-$ROOT/ThirdParty/RhwpNative}"
OUT="${TMPDIR:-/tmp}/ssgi-ui-probe"
mkdir -p "$OUT"
# 코드도 엔진도 그대로면 지난번에 만든 것을 쓴다.
if [[ ! -x "$OUT/uiprobe" || "$(cat "$OUT/native" 2>/dev/null)" != "$NATIVE" \
    || -n "$(find "$ROOT/SsGi" "$ROOT/tools/ui-probe" "$NATIVE/lib" -type f -newer "$OUT/uiprobe" -print -quit)" ]]; then
    rm -f "$OUT/uiprobe"
    DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" xcrun swiftc -Onone -swift-version 5 \
        -default-isolation MainActor -enable-upcoming-feature MemberImportVisibility \
        -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances \
        -target arm64-apple-macos27.0 -module-name SsGi \
        -I "$NATIVE/include" -L "$NATIVE/lib" \
        $(find "$ROOT/SsGi" -name "*.swift" ! -name "SsGiApp.swift") "$ROOT/tools/ui-probe/main.swift" \
        -o "$OUT/uiprobe" 2>&1 | grep -v "^ld: warning" || true
    [[ -x "$OUT/uiprobe" ]] || { echo "시험 프로그램을 빌드하지 못했다" >&2; exit 1; }
    echo "$NATIVE" > "$OUT/native"
fi
PICTURES="$1"; shift
[[ $# -gt 0 ]] || set -- edit keys clipboard saving panels shape list style
for section in "$@"; do
    ( code=0; "$OUT/uiprobe" "$PICTURES" "$section" > "$OUT/${section:t}.log" 2>&1 || code=$?; echo "끝남 $code" >> "$OUT/${section:t}.log" ) &
done
wait
failed=0
for section in "$@"; do
    echo "== ${section:t}"
    grep -v "LAYOUT_\|^\[hwp5\]" "$OUT/${section:t}.log"
    tail -1 "$OUT/${section:t}.log" | grep -q "끝남 0" || failed=1
done
exit $failed
