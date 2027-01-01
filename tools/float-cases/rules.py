"""한컴 뷰어에서 확인한 규칙으로 표와 글줄의 자리를 계산한다. 엔진 코드를 쓰지 않는 독립된 정답표다.

길이는 HWPUNIT(1 mm = 283.465). 세로는 본문 위끝 기준이다.
"""

from cases import CASES, text


def mm(value):
    return round(value * 283.465)


TOP = mm(10) + mm(15)  # 머리말 + 위 여백
BODY = 84186 - TOP - mm(15) - mm(10)
LEFT, WIDTH = mm(20), mm(170)
LINE, GAP = 1000, 600
MARGIN = 141
CAPTION = 850 + 1000


class Box:
    def __init__(self, left, width, top, height, is_fixed):
        self.left, self.right = left, left + width
        self.top, self.bottom = top, top + height
        self.is_fixed = is_fixed

    def hits(self, left, right, top, height):
        return self.left < right and left < self.right and self.top < top + height and top < self.bottom


def clear(left, right, top, height, boxes):
    """겹치는 상자가 없을 때까지 아래로 내린다."""
    while True:
        hit = [box for box in boxes if box.hits(left, right, top, height)]
        if not hit:
            return top
        top = max(box.bottom for box in hit)


def clear_line(top, boxes):
    return clear(LEFT, LEFT + WIDTH, top, LINE, boxes)


class Layout:
    """경우 하나의 자리. `line_count(문단)` 은 그 문단의 글줄 수다."""

    def __init__(self, name, line_count):
        self.line_count = line_count
        self.pages = [[]]
        self.page = 0
        self.flow = 0
        self.paragraph = 0
        self.tables = []  # (쪽, 문단, 컨트롤, 왼쪽, 위, 높이 또는 None)
        self.lines = []  # (쪽, 문단, 위)
        self.saved = {}  # 문단 → [(위, 너비)]: 한컴이 저장할 줄 정보
        self.has_split = False
        self.put_text(1, True)
        for index, paragraph in enumerate(CASES[name] + [[text("뒤의 글")]]):
            if index == 0 or paragraph[0].get("page_break"):
                used = [number for number, boxes in enumerate(self.pages) if boxes]
                self.page = max([self.page] + used) + 1
                self.flow = 0
            if "text" in paragraph[0]:
                self.put_text(line_count(self.paragraph), True)
            else:
                self.put_host([item for item in paragraph if "text" not in item], any("text" in item for item in paragraph))

    def boxes(self, page):
        while len(self.pages) <= page:
            self.pages.append([])
        return self.pages[page]

    def put_text(self, count, is_visible):
        """글줄을 줄마다 띠를 피해 놓는다."""
        top = self.flow
        for _ in range(count):
            while True:
                line = clear_line(top, self.boxes(self.page))
                if line + LINE <= BODY:
                    break
                self.page, top = self.page + 1, 0
            if is_visible:
                self.lines.append((self.page + 1, self.paragraph, line))
            self.saved.setdefault(self.paragraph, []).append((line, WIDTH))
            top = line + LINE + GAP
        self.flow = top
        self.paragraph += 1

    def put_host(self, tables, has_text):
        start = self.page
        fixed = {
            index: self.fixed_box(table)
            for index, table in enumerate(tables)
            if table["anchor"] != "PARA" and "wrap" not in table
        }
        # 줄은 선언 순서와 상관없이 모든 고정 표를 피한다. 틈이 없으면 줄만 다음 쪽으로 간다.
        home, origin = start, clear_line(self.flow, self.boxes(start) + list(fixed.values()))
        while origin + LINE > BODY:
            home += 1
            origin = clear_line(0, self.boxes(home))
        own = None
        for index, table in enumerate(tables):
            if "wrap" in table:
                self.record(start, index, table, mm(table["y"]) - TOP + MARGIN)
            elif index in fixed:
                self.boxes(start).append(fixed[index])
                self.record(start, index, table, fixed[index].top + MARGIN)
            else:
                own = self.put_flow(index, table, home, origin)
        self.page = home
        # 표 하나뿐인 빈 문단의 줄은 그 표가 제자리에서 줄을 덮으면 표에 흡수된다.
        if len(tables) == 1 and not has_text and own and own[0] == home and own[1].hits(LEFT, LEFT + WIDTH, origin, LINE):
            self.flow = origin
            self.saved[self.paragraph] = [(origin, 0)]
            self.paragraph += 1
            return
        self.flow = origin
        self.put_text(self.line_count(self.paragraph) if has_text else 1, has_text)

    def fixed_box(self, table):
        top = mm(table["y"]) - (TOP if table["anchor"] == "PAPER" else 0)
        return Box(mm(table["x"]), mm(table["w"]) + 2 * MARGIN, top, mm(table["h"]) + 2 * MARGIN, True)

    def record(self, page, index, table, top, height=-1):
        left = (LEFT if table["anchor"] == "PARA" else 0) + mm(table["x"]) + MARGIN
        rows = table.get("rows", 1)
        self.tables.append((page + 1, self.paragraph, index, left, top, mm(table["h"]) // rows * rows if height == -1 else height))

    def put_flow(self, index, table, home, origin):
        """흐르는 표를 놓고 (쪽, 상자) 를 돌려준다. 나뉘면 마지막 조각이다."""
        rows = table.get("rows", 1)
        height = mm(table["h"]) // rows * rows
        caption = CAPTION if "caption" in table else 0
        above = caption if table.get("caption_side") == "TOP" else 0
        full, bare = height + 2 * MARGIN + caption, height + 2 * MARGIN + above
        left, width = LEFT + mm(table["x"]), mm(table["w"]) + 2 * MARGIN
        natural = max(origin + mm(table["y"]), 0)
        if not table["limited"]:
            box = Box(left, width, natural, full, False)
            self.boxes(home).append(box)
            self.record(home, index, table, natural + MARGIN + above)
            return home, box

        page = home
        while True:
            boxes = self.boxes(page)
            top = clear(left, left + width, natural if page == home else 0, full, boxes)
            if top + full <= BODY:
                is_whole = True
                break
            # 밀리지 않은 표나 빈 쪽의 첫머리에 온 표는 거기서 나눈다. 아래 캡션은 넘쳐도 둔다.
            in_place = top <= max(natural, origin) if page == home else not boxes
            if in_place and top + bare <= BODY:
                is_whole = True
                break
            if in_place and (table.get("splits") or page > home):
                is_whole = not table.get("splits")
                break
            page += 1
        if is_whole:
            box = Box(left, width, top, full, False)
            self.boxes(page).append(box)
            self.record(page, index, table, top + MARGIN + above)
            return page, box

        self.has_split = True
        self.record(page, index, table, top + MARGIN + above, None)
        self.boxes(page).append(Box(left, width, top, BODY - top, False))
        rest = height - (BODY - top - 2 * MARGIN - above)
        box = self.boxes(page)[-1]
        while rest >= LINE + MARGIN:  # 한 줄이 안 되는 자투리는 버린다
            page += 1
            is_last = rest <= BODY - 2 * MARGIN
            part = rest if is_last else BODY - 2 * MARGIN
            self.record(page, index, table, MARGIN, part if is_last else None)
            box = Box(left, width, 0, part + 2 * MARGIN + (caption - above) if is_last else BODY, False)
            self.boxes(page).append(box)
            rest -= part
        return page, box
