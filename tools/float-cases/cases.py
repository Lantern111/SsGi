"""떠 있는 표의 배치 시험: 경우 정의. 길이는 mm, 경우마다 새 쪽에서 시작하고 끝에 "뒤의 글" 한 줄이 붙는다.

본문은 A4 에서 x 20~190, y 25~272 이다. 경우의 값은 문단 목록이고, 문단은 표와 글의 목록이다.
모든 경우의 모양은 한컴 뷰어 12.31 에서 눈으로 확인했다 (`rules.py` 가 그 규칙이다).
"""


def fixed(name, y, x, w, h, **more):
    """종이에 고정한 자리차지 표."""
    return dict(name=name, anchor="PAPER", y=y, x=x, w=w, h=h, limited=False, **more)


def flow(name, offset, h, w=160, x=3, **more):
    """문단을 따라 흐르는 자리차지 표 ("쪽 영역 안으로 제한"이 켜져 있다)."""
    return dict(dict(name=name, anchor="PARA", y=offset, x=x, w=w, h=h, limited=True), **more)


def text(words, page_break=False):
    return dict(text=words, page_break=page_break)


def long(name, rows, **more):
    """한 줄이 10 mm 이고 쪽 경계에서 나뉘는 표."""
    return flow(name, more.pop("offset", 0), rows * 10, rows=rows, splits=True, **more)


SMALL = fixed("작은표", 28, 23, 28, 5)
APPROVAL = fixed("결재", 39, 133, 54, 19)
TOP_APPROVAL = fixed("결재", 25.5, 133, 54, 19)
BODY = fixed("본표", 60, 24, 160, 199)
WHOLE = fixed("전체표", 25.5, 24, 160, 245)
PARAGRAPH = "여러 줄이 되는 긴 글이 띠를 만나면 줄마다 어디로 가는지 본다. " * 9
WIDE = dict(w=169, x=0)

CASES = {
    # 고정 표와 흐르는 표가 한 문단에 있다
    "1": [[SMALL, APPROVAL, flow("흐름1", -8, 238), flow("흐름2", -9, 245), BODY]],
    "2": [[SMALL, APPROVAL, flow("흐름", -8, 238)]],
    "3": [[SMALL, APPROVAL, flow("흐름", 0, 100)]],
    "4": [[flow("흐름", 0, 100), APPROVAL]],
    "5": [[APPROVAL, flow("좁은흐름", 0, 100, w=60)]],
    "6": [[APPROVAL, flow("겹침허용", 0, 100, overlap=True)]],
    "8": [[dict(APPROVAL, anchor="PAGE", y=14), flow("흐름", 0, 100)]],
    "9": [[dict(APPROVAL, name="글앞", wrap="IN_FRONT_OF_TEXT"), flow("흐름", 0, 100)]],
    "10": [[APPROVAL, flow("쪽제한끔", 0, 100, limited=False)]],
    "11": [[APPROVAL, flow("흐름1", 0, 100), flow("흐름2", 0, 100)]],
    "12": [[flow("흐름1", 0, 100), flow("흐름2", 0, 100), BODY]],
    "14": [[APPROVAL, flow("흐름", 0, 230)], [text("쪽 나누기 뒤의 글", page_break=True)]],
    "17": [[text("앞의 글 한 줄")], [APPROVAL, flow("흐름", 0, 100)]],
    "18": [[APPROVAL, flow("흐름1", 0, 238), flow("흐름2", 0, 100), flow("흐름3", 0, 100)]],
    "51": [[TOP_APPROVAL, SMALL]],
    # 앞 문단에 고정한 표
    "7": [[APPROVAL], [flow("흐름", 0, 100)]],
    "15": [[APPROVAL], [flow("큰흐름", 0, 238)]],
    "44": [[APPROVAL], [flow("흐름", 0, 100, w=60)]],
    "45": [[APPROVAL], [flow("흐름", 0, 100, w=60)], [flow("흐름2", 0, 60, w=60)]],
    "46": [[text("앞의 글")], [dict(APPROVAL, y=100)], [flow("흐름", 0, 40)], [flow("흐름2", 0, 40)]],
    "49": [[TOP_APPROVAL]],
    "50": [[TOP_APPROVAL], [flow("흐름", 0, 60)]],
    "52": [[text("앞의 글")], [dict(APPROVAL, y=32)], [text("사이 글")], [flow("흐름", 0, 60)]],
    # 나뉘는 긴 표
    "13": [[APPROVAL, long("나눔표", 24)]],
    "16": [[APPROVAL], [long("나눔표", 24)]],
    "21": [[APPROVAL, long("긴표", 30)]],
    "22": [[BODY, long("긴표", 30)]],
    "23": [[APPROVAL, flow("흐름1", 0, 100), long("긴표", 30), flow("흐름2", 0, 60)]],
    "24": [[APPROVAL], [long("긴표", 30)]],
    "26": [[dict(APPROVAL, y=100), long("긴표", 30)]],
    "28": [[TOP_APPROVAL, long("나눔표", 24)]],
    "33": [[TOP_APPROVAL, long("긴표", 30)]],
    "34": [[TOP_APPROVAL, long("긴표", 30, offset=-10)]],
    # 캡션
    "19": [[APPROVAL, long("캡션 나눔표", 24, caption="캡션")]],
    "20": [[APPROVAL, flow("캡션 통표", 0, 240, rows=24, caption="캡션")]],
    "25": [[APPROVAL, flow("캡션 작은표", 0, 60, caption="캡션"), flow("흐름", 0, 60)]],
    "27": [[APPROVAL, long("위캡션 나눔표", 24, caption="캡션", caption_side="TOP")]],
    "29": [[APPROVAL, flow("캡션표", 0, 210, caption="캡션")]],
    # 글이 있는 문단과 여러 줄짜리 글
    "30": [[APPROVAL, flow("흐름", 0, 100), text("호스트 글")]],
    "31": [[APPROVAL, flow("흐름", 0, 100), text(PARAGRAPH)]],
    "32": [[APPROVAL, flow("흐름", 0, 100)], [text(PARAGRAPH)]],
    "35": [[flow("흐름", 0, 100), APPROVAL, text("호스트 글")]],
    "36": [[text("앞의 글")], [flow("흐름", 0, 100), text("호스트 글")]],
    "58": [[APPROVAL, text("호스트 글")], [flow("흐름", 0, 100)]],
    "59": [[APPROVAL, text("호스트 글")], [long("긴표", 30)]],
    "60": [[APPROVAL], [flow("흐름", 0, 100, w=60)], [flow("흐름2", 0, 60, w=60), text("호스트 글")]],
    "61": [[APPROVAL, text(PARAGRAPH)], [flow("흐름", 0, 60)]],
    # 빈 줄의 흡수
    "37": [[flow("흐름", 0, 60)]],
    "38": [[flow("꽉찬흐름", 0, 60, **WIDE)]],
    "39": [[APPROVAL, flow("꽉찬흐름", 0, 60, **WIDE)]],
    "40": [[flow("꽉찬흐름", 0, 60, **WIDE), APPROVAL]],
    "41": [[TOP_APPROVAL, flow("꽉찬흐름", 0, 60, **WIDE)]],
    "42": [[text("앞의 글")], [flow("꽉찬흐름", 0, 60, **WIDE)]],
    "43": [[text("앞의 글")], [flow("꽉찬흐름", 0, 40, **WIDE)], [flow("꽉찬흐름2", 0, 40, **WIDE)]],
    "47": [[text("앞의 글")], [flow("흐름", 10, 40)]],
    "48": [[flow("흐름1", 0, 40), flow("흐름2", 0, 40)]],
    # 줄이 들어갈 틈이 없는 쪽
    "53": [[WHOLE]],
    "54": [[WHOLE, flow("흐름", 0, 60)]],
    "55": [[text("앞의 글")], [fixed("전체표", 32, 24, 160, 239), flow("흐름", 0, 60)]],
    "56": [[flow("흐름", 0, 60), WHOLE]],
    "57": [[text("앞의 글")], [fixed("전체표", 32, 24, 160, 239)], [flow("흐름", 0, 60)]],
}

# 바깥 여백(5 mm)과 기준·정렬: 한컴은 여백을 포함한 상자를 놓고 표는 그 안쪽에 그린다. (왼쪽, 오른쪽) 끝
MARGIN = 5
SIDES = {
    ("PAPER", "LEFT"): (25, 65),
    ("PAPER", "RIGHT"): (145, 185),
    ("PAPER", "CENTER"): (85, 125),
    ("PAGE", "LEFT"): (45, 85),
    ("PAGE", "RIGHT"): (125, 165),
    ("PAGE", "CENTER"): (85, 125),
    ("COLUMN", "LEFT"): (45, 85),
    ("COLUMN", "RIGHT"): (125, 165),
    ("PARA", "LEFT"): (45, 85),
    ("PARA", "RIGHT"): (125, 165),
}
