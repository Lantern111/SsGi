#!/bin/zsh
# rhwp 를 새 버전으로 올릴 때, SsGi 패치를 새 소스에 세 갈래로 합친다.
#
#   scripts/merge-rhwp.sh <새 태그> <빈 작업 폴더>
#
# 지금 버전(fetch-rhwp.sh 의 RHWP_TAG)에 패치를 얹은 것과 새 버전을 견주므로, 업스트림도 우리도 고친 곳만
# 겹침으로 남는다. ThirdParty/rhwp 는 건드리지 않는다. 그다음 할 일은 docs/worklog.md 의 "rhwp 올리기"에 있다.
set -euo pipefail

ROOT="${0:A:h:h}"
NEW="${1:?새 태그를 적으세요 (예: v0.9.4)}"
WORK="${2:?작업 폴더를 적으세요}"
OLD="$(sed -n 's/^RHWP_TAG="${RHWP_TAG:-\(.*\)}"$/\1/p' "$ROOT/scripts/fetch-rhwp.sh")"

git clone --filter=blob:none --no-checkout --depth 1 --branch "$OLD" https://github.com/edwardkim/rhwp.git "$WORK"
cd "$WORK"
git sparse-checkout init --no-cone
cp "$ROOT/scripts/rhwp-files.txt" .git/info/sparse-checkout
git fetch -q --depth 1 origin tag "$NEW"
git config user.name ssgi && git config user.email ssgi@localhost && git config merge.conflictStyle diff3

git checkout -q "$OLD"
git apply --index "$ROOT"/patches/rhwp/*.patch
git commit -q -m "SsGi ($OLD)"
ours="$(git rev-parse HEAD)"
git checkout -q "$NEW"
# 이름 바뀐 파일을 찾으려면 저장소의 모든 파일(수 GB)을 받아야 하므로 찾지 않는다.
git cherry-pick --no-commit -X no-renames "$ours" > /dev/null 2>&1 || true

echo "$OLD → $NEW 합침: $WORK"
echo "손으로 풀 파일:"
git status --short | grep -E '^(UU|AA|DU|UD) ' || echo "   없음"
