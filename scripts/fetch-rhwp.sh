#!/bin/zsh
# rhwp 엔진 소스를 ThirdParty/rhwp 에 받는다.
# 저장소에는 작업 기록(mydocs, 약 5GB)과 참고 PDF·샘플 문서 수천 개가 있어서,
# 네이티브 라이브러리 빌드에 필요한 폴더만 sparse checkout 으로 받는다 (rhwp-files.txt, 약 3,500개 파일).
set -euo pipefail

RHWP_TAG="${RHWP_TAG:-v0.9.3}"
ROOT="${0:A:h:h}"
DEST="$ROOT/ThirdParty/rhwp"

if [[ -d "$DEST/.git" ]]; then
    have="$(git -C "$DEST" describe --tags 2>/dev/null || true)"
    if [[ "$have" != "$RHWP_TAG" ]]; then
        echo "ThirdParty/rhwp 에 다른 버전(${have:-알 수 없음})이 있어요." >&2
        echo "거기서 고친 것을 patches/rhwp 에 저장했는지 확인하고, 폴더를 지운 뒤 다시 실행하세요." >&2
        exit 1
    fi
else
    # 언제든 다시 받을 수 있으니 iCloud 에 올리지 않는다 (문서 폴더를 동기화하는 맥). 올리면 폴더를 새로 받았을 때
    # 옛 파일이 "이름 2" 라는 사본으로 되살아나고, 오래 안 쓴 소스가 iCloud 로 내려가서 빌드가 느려진다.
    mkdir -p "$DEST"
    xattr -w "com.apple.fileprovider.ignore#P" 1 "$DEST"
    git clone --filter=blob:none --no-checkout --depth 1 --branch "$RHWP_TAG" \
        https://github.com/edwardkim/rhwp.git "$DEST"
fi

cd "$DEST"
git sparse-checkout init --no-cone
cp "$ROOT/scripts/rhwp-files.txt" .git/info/sparse-checkout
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
