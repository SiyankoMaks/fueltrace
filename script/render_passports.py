"""Render the classroom passport fixtures from data/example.json."""

import argparse
import json
from datetime import date
from pathlib import Path
from xml.sax.saxutils import escape

from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle


ROOT = Path(__file__).resolve().parents[1]
INK = colors.HexColor("#142835")
MUTED = colors.HexColor("#465D68")
ACCENT = colors.HexColor("#006253")
RULE = colors.HexColor("#CBD7DD")


def render(passport, path):
    styles = {
        "kicker": ParagraphStyle("Kicker", fontName="PassportBold", fontSize=11, leading=15, textColor=ACCENT),
        "title": ParagraphStyle("Title", fontName="PassportBold", fontSize=28, leading=33, textColor=INK),
        "section": ParagraphStyle("Section", fontName="PassportBold", fontSize=16, leading=21, textColor=INK),
        "body": ParagraphStyle("Body", fontName="Passport", fontSize=11, leading=15, textColor=INK),
        "label": ParagraphStyle("Label", fontName="Passport", fontSize=10, leading=14, textColor=MUTED),
        "header": ParagraphStyle("Header", fontName="PassportBold", fontSize=10, leading=14, textColor=INK),
    }

    def paragraph(text, style="body"):
        return Paragraph(escape(text), styles[style])

    def table(rows, widths, style):
        return Table(rows, colWidths=widths, hAlign="LEFT", style=TableStyle([
            ("VALIGN", (0, 0), (-1, -1), "TOP"),
            ("TOPPADDING", (0, 0), (-1, -1), 9),
            ("BOTTOMPADDING", (0, 0), (-1, -1), 9),
            *style,
        ]))

    issued_on = date.fromisoformat(passport["issuedOn"]).strftime("%d.%m.%Y")
    grade = passport["grade"].replace("AI-", "АИ-", 1)
    details = [
        ("Номер паспорта", passport["number"]),
        ("Дата выдачи", issued_on),
        ("Идентификатор паспорта", passport["passportId"]),
        ("Номер партии", passport["batchId"]),
        ("Марка бензина", grade),
        ("Изготовитель", passport["manufacturer"]),
    ]
    test_rows = [[paragraph(text, "header") for text in ("Показатель", "Результат", "Единица")]]
    for test in passport["tests"]:
        value = str(test["value"]).replace(".", ",")
        test_rows.append([paragraph(test["name"]), paragraph(value), paragraph(test["unit"])])

    path.parent.mkdir(parents=True, exist_ok=True)
    document = SimpleDocTemplate(
        str(path), pagesize=A4, invariant=True, leftMargin=48, rightMargin=48, topMargin=53, bottomMargin=48,
        title=f"Паспорт качества {passport['passportId']}", author="FuelTrace",
    )
    story = [
        paragraph("FUELTRACE  /  УЧЕБНЫЙ ОБРАЗЕЦ", "kicker"),
        Spacer(1, 13),
        paragraph("Паспорт качества бензина", "title"),
        Spacer(1, 21),
        table(
            [[paragraph(label, "label"), paragraph(value)] for label, value in details],
            [177, 315],
            [("LINEBELOW", (0, 0), (-1, -1), 0.5, RULE)],
        ),
        Spacer(1, 25),
        paragraph("Результаты испытаний", "section"),
        Spacer(1, 9),
        table(test_rows, [324, 84, 84], [
            ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#E8F3EF")),
            ("LINEBELOW", (0, 1), (-1, -1), 0.5, RULE),
        ]),
        Spacer(1, 16),
        paragraph(f"Показатели приведены для партии {passport['batchId']}.", "label"),
    ]

    def draw_footer(canvas, doc):
        canvas.setStrokeColor(RULE)
        canvas.line(54, 74, A4[0] - 54, 74)
        canvas.setFillColor(MUTED)
        canvas.setFont("Passport", 10)
        canvas.drawString(54, 54, "Учебный документ. Изготовитель и результаты испытаний вымышлены.")
        canvas.drawRightString(A4[0] - 54, 54, str(doc.page))

    document.build(story, onFirstPage=draw_footer, onLaterPages=draw_footer)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--regular-font", type=Path, required=True)
    parser.add_argument("--bold-font", type=Path, required=True)
    args = parser.parse_args()

    pdfmetrics.registerFont(TTFont("Passport", str(args.regular_font)))
    pdfmetrics.registerFont(TTFont("PassportBold", str(args.bold_font)))
    data = json.loads((ROOT / "data/example.json").read_text(encoding="utf-8"))
    passports = {passport["batchId"]: passport for passport in data["passports"]}
    for passport in passports.values():
        render(passport, args.output / passport["pdfPath"])

    scenario = data["passportCheck"]
    original = passports[scenario["batchId"]]
    tests = [dict(test) for test in original["tests"]]
    sulfur = next(test for test in tests if test["name"] == "Массовая доля серы")
    sulfur["value"] = 8.4
    render(dict(original, tests=tests), args.output / scenario["alteredPdfPath"])


if __name__ == "__main__":
    main()
