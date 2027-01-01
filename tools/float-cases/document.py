"""경우 하나를 담은 HWPX 를 만든다. 틀은 SsGi 가 만든 문서(표 하나)에서 가져온다."""

import io
import re
import zipfile

from cases import CASES, MARGIN as WIDE_MARGIN, SIDES, fixed, text
from rules import GAP, LINE, MARGIN, mm

SECTION = "Contents/section0.xml"


class Writer:
    def __init__(self, border, saved):
        self.border = border
        self.saved = saved  # 문단 → [(위, 너비)]. 있으면 한컴이 저장한 것처럼 줄 정보를 넣는다
        self.paragraph = 0
        self.id = 10

    def line_info(self, lines):
        return "<hp:linesegarray>" + "".join(
            f'<hp:lineseg textpos="0" vertpos="{top}" vertsize="{LINE}" textheight="{LINE}" baseline="850" '
            f'spacing="{GAP}" horzpos="0" horzsize="{width}" flags="393216"/>' for top, width in lines
        ) + "</hp:linesegarray>"

    def paragraph_end(self):
        lines = self.saved.get(self.paragraph) if self.saved else None
        self.paragraph += 1
        return (self.line_info(lines) if lines else "") + "</hp:p>"

    def body(self, runs, page_break):
        self.id += 1
        return (f'<hp:p id="{self.id}" paraPrIDRef="0" styleIDRef="0" pageBreak="{int(page_break)}" columnBreak="0" merged="0">'
                f'<hp:run charPrIDRef="0">{runs}</hp:run>' + self.paragraph_end())

    def sublist(self, words, width, align):
        lines = self.line_info([(0, width)]) if self.saved else ""
        return ('<hp:subList id="" textDirection="HORIZONTAL" lineWrap="BREAK" '
                f'vertAlign="{align}" linkListIDRef="0" linkListNextIDRef="0" textWidth="0" textHeight="0" hasTextRef="0" hasNumRef="0">'
                '<hp:p id="0" paraPrIDRef="0" styleIDRef="0" pageBreak="0" columnBreak="0" merged="0">'
                f'<hp:run charPrIDRef="0"><hp:t>{words}</hp:t></hp:run>{lines}</hp:p></hp:subList>')

    def table(self, name, table):
        self.id += 1
        width, height, rows = mm(table["w"]), mm(table["h"]), table.get("rows", 1)
        across = table.get("across") or ("COLUMN" if table["anchor"] == "PARA" else "PAPER")
        margins = " ".join(f'{side}="{table.get("margin", MARGIN)}"' for side in ("left", "right", "top", "bottom"))
        caption = ""
        if "caption" in table:
            caption = (f'<hp:caption side="{table.get("caption_side", "BOTTOM")}" fullSz="0" width="8504" gap="850" lastWidth="{width}">'
                       + self.sublist(table["caption"], width, "TOP") + "</hp:caption>")
        cells = "".join(
            f'<hp:tr><hp:tc name="" header="0" hasMargin="0" protect="0" editable="0" dirty="0" borderFillIDRef="{self.border}">'
            + self.sublist(name if rows == 1 else f"{name} {row + 1}줄", width - 1020, "CENTER")
            + f'<hp:cellAddr colAddr="0" rowAddr="{row}"/><hp:cellSpan colSpan="1" rowSpan="1"/>'
            f'<hp:cellSz width="{width}" height="{height // rows}"/><hp:cellMargin left="510" right="510" top="141" bottom="141"/></hp:tc></hp:tr>'
            for row in range(rows)
        )
        return (
            f'<hp:tbl id="{self.id}" zOrder="{self.id}" numberingType="TABLE" textWrap="{table.get("wrap", "TOP_AND_BOTTOM")}" '
            f'textFlow="BOTH_SIDES" lock="0" dropcapstyle="None" pageBreak="{"CELL" if table.get("splits") else "NONE"}" repeatHeader="0" '
            f'rowCnt="{rows}" colCnt="1" cellSpacing="0" borderFillIDRef="{self.border}" noAdjust="0">'
            f'<hp:sz width="{width}" widthRelTo="ABSOLUTE" height="{height}" heightRelTo="ABSOLUTE" protect="0"/>'
            f'<hp:pos treatAsChar="0" affectLSpacing="0" flowWithText="{int(table["limited"])}" allowOverlap="{int(table.get("overlap", False))}" '
            f'holdAnchorAndSO="0" vertRelTo="{table["anchor"]}" horzRelTo="{across}" vertAlign="TOP" horzAlign="{table.get("align", "LEFT")}" '
            f'vertOffset="{mm(table["y"]) % (1 << 32)}" horzOffset="{mm(table["x"])}"/>'
            f'<hp:outMargin {margins}/>{caption}<hp:inMargin left="510" right="510" top="141" bottom="141"/>{cells}</hp:tbl>'
        )


def build(base, paragraphs, name, saved=None):
    """`paragraphs` 를 둘째 쪽부터 담은 HWPX."""
    source = zipfile.ZipFile(io.BytesIO(base))
    xml = source.read(SECTION).decode()
    border = re.search(r'<hp:tc [^>]*borderFillIDRef="(\d+)"', xml)[1]
    xml = re.sub(r"<hp:margin [^>]*/>",
                 f'<hp:margin header="{mm(10)}" footer="{mm(10)}" gutter="0" left="{mm(20)}" right="{mm(20)}" top="{mm(15)}" bottom="{mm(15)}"/>',
                 xml, count=1)
    writer = Writer(border, saved)
    # 첫 문단의 구역 설정까지만 쓰고 나머지 본문은 새로 쓴다.
    head = xml[:re.search(r'<hp:run charPrIDRef="\d+"><hp:tbl', xml).start()]
    body = head + '<hp:run charPrIDRef="0"><hp:t>배치 시험</hp:t></hp:run>' + writer.paragraph_end()
    for index, paragraph in enumerate(paragraphs):
        runs = "".join(writer.table(f'{name}번 {item["name"]}', item) for item in paragraph if "text" not in item)
        words = "".join(item["text"] for item in paragraph if "text" in item)
        page_break = index == 0 or paragraph[0].get("page_break", False)
        body += writer.body(f"{runs}<hp:t>{words}</hp:t>", page_break)
    body += writer.body(f"<hp:t>{name}번 뒤의 글</hp:t>", False) + "</hs:sec>"

    output = io.BytesIO()
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as target:
        for item in source.infolist():
            # 이 표시가 있으면 엔진이 자기가 만든 문서로 보고 다르게 읽는다.
            if item.filename == "META-INF/rhwp-hwp5-origin":
                continue
            data = body.encode() if item.filename == SECTION else source.read(item.filename)
            target.writestr(item.filename, data, zipfile.ZIP_STORED if item.filename == "mimetype" else zipfile.ZIP_DEFLATED)
    return output.getvalue()


def build_case(base, name, saved=None):
    return build(base, CASES[name], name, saved)


def build_margins(base, wrap):
    """기준과 정렬마다 바깥 여백이 큰 표 하나씩."""
    tables = [
        fixed(f"{across} {align}", 30 + 23 * index, 0 if align == "CENTER" else 20, 40, 15,
              across=across, align=align, margin=mm(WIDE_MARGIN), wrap=wrap)
        for index, (across, align) in enumerate(SIDES)
    ]
    return build(base, [tables], "여백")
