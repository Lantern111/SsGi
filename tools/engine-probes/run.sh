#!/bin/zsh
# 앱의 엔진 코드(SsGi/Engine)로 시험 프로그램을 빌드해서 실행한다. 화면 없이 엔진 동작을 확인할 때 쓴다.
# 사용법: tools/engine-probes/run.sh <cellprobe|clipprobe|layoutprobe|viewprobe|startprobe> <문서> [인자…]
# 먼저 scripts/build-rhwp.sh 로 ThirdParty/RhwpNative 를 만들어 두어야 한다.
set -euo pipefail
ROOT="${0:A:h:h:h}"
NAME="$1"; shift
OUT="${TMPDIR:-/tmp}/ssgi-probe-$NAME"
mkdir -p "$OUT"
cp "$ROOT/tools/engine-probes/$NAME.swift" "$OUT/main.swift"
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" xcrun swiftc -O -swift-version 5 \
    -I "$ROOT/ThirdParty/RhwpNative/include" -L "$ROOT/ThirdParty/RhwpNative/lib" \
    "$ROOT"/SsGi/Engine/*.swift "$ROOT/SsGi/Editor/EditingSession.swift" "$ROOT/SsGi/Document/DocumentFormat.swift" "$OUT/main.swift" \
    -o "$OUT/$NAME" 2>&1 | grep -v "^ld: warning" || true
"$OUT/$NAME" "$@" 2>&1 | grep -v LAYOUT_OVERFLOW
