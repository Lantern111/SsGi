#!/bin/zsh
# rhwp 엔진 소스를 ThirdParty/rhwp 에 받는다.
# 저장소에는 작업 기록(mydocs, 약 5GB)과 참고 PDF·샘플 문서 수천 개가 있어서,
# 네이티브 라이브러리 빌드에 필요한 폴더만 sparse checkout 으로 받는다 (약 3,200개 파일).
set -euo pipefail

RHWP_TAG="${RHWP_TAG:-v0.9.0}"
ROOT="${0:A:h:h}"
DEST="$ROOT/ThirdParty/rhwp"

if [[ ! -d "$DEST/.git" ]]; then
    mkdir -p "$ROOT/ThirdParty"
    git clone --filter=blob:none --no-checkout --depth 1 --branch "$RHWP_TAG" \
        https://github.com/edwardkim/rhwp.git "$DEST"
fi

cd "$DEST"
git sparse-checkout init --no-cone
cat > .git/info/sparse-checkout <<'EOF'
/*
!/*/
/src/
/crates/
/vendor/
!/vendor/npm/
/bindings/Native/
/bindings/swift/
/tools/rhwp-subsecond/
/tools/batch-convert/
/tools/llm_verifier/verdict_protocol/
/tools/llm_verifier/claim_bind/
/tools/llm_verifier/criteria_decomp/
/assets/
/ttfs/
/template/
/data/
/tests/generated/
# 아래는 소스가 include_bytes!/include_str! 로 직접 끌어다 쓰는 파일들
/saved/blank2010.hwp
/samples/hml/formatting_table.hml
/samples/hwpx/aift.hwpx
/samples/hwpx/ref/ref_empty.hwpx
/samples/render-p35-font-native-bitmap.hwpx
/tests/fixtures/fonts/
/tests/fixtures/native_font_family_names/
/mydocs/manual/agent_knowledge_map.md
/mydocs/manual/agent_troubleshooting_guide.md
/mydocs/manual/gym_optional_tool.md
/mydocs/manual/recipes/
/mydocs/tech/agent_roadmap/atlas_r1_r200.md
EOF
git fetch --depth 1 origin tag "$RHWP_TAG"
# 느린 연결에서 몇 시간씩 멈추지 않게, 1분 넘게 1KB/s 미만이면 실패로 끝낸다.
git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 checkout -q "$RHWP_TAG"

# SsGi 가 rhwp 에 더한 변경(patches/rhwp). 업스트림에 반영되면 해당 패치를 지운다.
for patch in "$ROOT"/patches/rhwp/*.patch(N); do
    if git apply --reverse --check "$patch" 2>/dev/null; then
        echo "이미 적용됨: ${patch:t}"
    else
        git apply "$patch"
        echo "적용함: ${patch:t}"
    fi
done
echo "rhwp $(git describe --tags) → $DEST"
