#!/bin/zsh
# 종이에 고정한 표와 글을 따라 흐르는 표의 배치를 한컴의 규칙과 견준다 (수십 초).
# 사용법: tools/float-cases/run.sh [경우 번호…]    다른 엔진으로 시험하려면 RHWP_NATIVE=<include·lib 가 든 폴더>
# 경우는 cases.py, 한컴 뷰어에서 확인한 규칙은 rules.py 에 있다. 만든 문서는 한컴 뷰어로 열어 직접 볼 수도 있다.
set -euo pipefail
HERE="${0:A:h}"
WORK="${TMPDIR:-/tmp}/ssgi-float-cases"
mkdir -p "$WORK"
"$HERE/../engine-probes/run.sh" floatprobe - base "$WORK/틀.hwpx"
PROBE="${TMPDIR:-/tmp}/ssgi-probe-floatprobe${RHWP_NATIVE:+-alt}/floatprobe"
python3 "$HERE/compare.py" "$PROBE" "$WORK" "$@"
echo "만든 문서: $WORK"
