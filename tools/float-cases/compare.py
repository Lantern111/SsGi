"""경우마다 문서를 만들어 엔진이 그린 자리를 규칙과 견준다.

사용법: compare.py <floatprobe> <작업 폴더> [경우 번호…]   (run.sh 가 부른다)
"""

import collections
import concurrent.futures
import pathlib
import subprocess
import sys

import rules
from cases import CASES, PARAGRAPH, SIDES
from document import build_case, build_margins

MM = 25.4 / 7200
# 저장된 줄 정보가 있는 문서에서 기존 엔진 경로의 결과가 한컴과 다른 경우. 고정한 자리차지 표가 없어서 이 배치와 상관없다.
KNOWN = {("9", True), ("47", True)}


def measure(probe, path):
    """floatprobe 가 찍은 표(쪽, 문단, 컨트롤 → 자리)와 글줄과 쪽 수."""
    run = subprocess.run([probe, path, "geom"], capture_output=True, text=True)
    tables, lines, pages = {}, [], 0
    for line in run.stdout.splitlines():
        kind, *values = line.split()
        if kind == "table":
            tables[tuple(map(int, values[:3]))] = [float(value) for value in values[3:]]
        elif kind == "line":
            lines.append((int(values[0]), int(values[1]), float(values[2])))
        elif kind == "pages":
            pages = int(values[0])
    if not pages:
        raise RuntimeError(f"엔진이 멈춤: {run.stdout[-200:]} {run.stderr[-200:]}")
    return tables, lines, pages


def check_case(probe, folder, base, name, is_saved):
    saved = None
    if is_saved:
        saved = rules.Layout(name, lambda paragraph: 1).saved
    path = folder / f"{name}{'-저장' if is_saved else ''}.hwpx"
    path.write_bytes(build_case(base, name, saved))
    tables, lines, pages = measure(probe, path)
    counts = collections.Counter(paragraph for _, paragraph, _ in lines)
    wanted = rules.Layout(name, lambda paragraph: counts.get(paragraph) or 1)

    problems = []
    for page, paragraph, control, left, top, height in wanted.tables:
        label = f"표 {paragraph}.{control} {page}쪽"
        found = tables.pop((page, paragraph, control), None)
        if not found:
            problems.append(f"{label}에 없음")
            continue
        left, top = left * MM, (top + rules.TOP) * MM
        # 나뉜 표의 끝은 줄 안에서 자르는 몫만큼 다를 수 있다. 첫 조각은 시작만 본다.
        room = 6.5 if wanted.has_split else 0.35
        if abs(found[0] - left) > 0.35 or abs(found[1] - top) > 0.35:
            problems.append(f"{label} 왼쪽 위 {found[0]:.1f},{found[1]:.1f} (규칙 {left:.1f},{top:.1f})")
        if height is not None and abs(found[3] - top - height * MM) > room:
            problems.append(f"{label} 아래 {found[3]:.1f} (규칙 {top + height * MM:.1f})")
    problems += [f"표 {paragraph}.{control} 가 {page}쪽에 더 있음" for page, paragraph, control in tables]
    expected = sorted((page, paragraph, (top + rules.TOP) * MM) for page, paragraph, top in wanted.lines)
    if len(expected) != len(lines):
        problems.append(f"글줄 {len(lines)}개 (규칙 {len(expected)}개)")
    for (page, paragraph, top), line in zip(sorted(lines), expected):
        room = 7 if wanted.has_split and page > 1 else 0.6
        if (page, paragraph) != line[:2] or abs(top - line[2]) > room:
            problems.append(f"글줄 {page}쪽 문단 {paragraph} {top:.1f} (규칙 {line[0]}쪽 문단 {line[1]} {line[2]:.1f})")
    if pages != len(wanted.pages):
        problems.append(f"{pages}쪽 (규칙 {len(wanted.pages)}쪽)")
    return problems


def check_margins(probe, folder, base, wrap):
    path = folder / f"여백-{wrap}.hwpx"
    path.write_bytes(build_margins(base, wrap))
    tables, _, _ = measure(probe, path)
    problems = []
    for index, (side, (left, right)) in enumerate(SIDES.items()):
        found = tables.get((2, 1, index))
        if not found or abs(found[0] - left) > 0.35 or abs(found[2] - right) > 0.35:
            problems.append(f"{side}: {found and [round(value, 1) for value in found]} (한컴 {left}~{right})")
    return problems


def main():
    probe, folder, *names = sys.argv[1:]
    folder = pathlib.Path(folder)
    base = (folder / "틀.hwpx").read_bytes()
    # 여러 줄짜리 글은 줄 나눔을 미리 알 수 없어 저장된 줄 정보를 만들 수 없다.
    jobs = {
        (name, is_saved): (check_case, name, is_saved)
        for name in names or sorted(CASES, key=int)
        for is_saved in (False, True)
        if not (is_saved and any(item.get("text") == PARAGRAPH for paragraph in CASES[name] for item in paragraph))
    }
    if not names:
        jobs |= {(f"여백 {wrap}", False): (check_margins, wrap) for wrap in ("TOP_AND_BOTTOM", "SQUARE", "IN_FRONT_OF_TEXT", "BEHIND_TEXT")}

    failed = 0
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        running = {key: pool.submit(job[0], probe, folder, base, *job[1:]) for key, job in jobs.items()}
        for (name, is_saved), job in running.items():
            problems = job.result()
            label = f"{name}{' (저장된 줄)' if is_saved else ''}"
            if (name, is_saved) in KNOWN:
                print("ℹ️" if problems else "🎉", label, "알려진 차이" if problems else "이제 맞음 — KNOWN 에서 빼세요")
            elif problems:
                failed += 1
                print("❌", label, "; ".join(problems[:5]))
    print(f"{len(jobs)}가지 중 " + (f"틀림 {failed}" if failed else "모두 규칙과 같음"))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
