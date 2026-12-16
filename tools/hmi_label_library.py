"""Make an EasyBuilder Pro label tag library (Excel) from hmi/spec/state_texts.csv.

One label per enum, named like the enum without "E_" (E_UnitState -> UnitState).
State n of the label is the short text for enum value n, so a Word Lamp or
Multi-state object reading the enum tag shows plain words. Values the enum does not
use are left blank. Import in EBPro: Project > Label > Import EXCEL File.

Usage: python3 tools/hmi_label_library.py hmi/spec/state_texts.csv out.xlsx
"""
import csv
import sys

import openpyxl

LANGUAGES = 8  # EBPro export always has 8 language columns per state


def main(src, dst):
    labels = {}
    for row in csv.DictReader(open(src, newline="", encoding="utf-8")):
        name = row["enum"][2:] if row["enum"].startswith("E_") else row["enum"]
        labels.setdefault(name, {})[int(row["value"])] = row["short_text"]
    states = max(max(v) for v in labels.values()) + 1

    book = openpyxl.Workbook()
    sheet = book.active
    header = ["Label tag name", "Description"]
    for s in range(states):
        header += ["Language %d, State  %d" % (lang, s) for lang in range(1, LANGUAGES + 1)]
    sheet.append(header)
    for name, texts in labels.items():
        row = [name, "generated from E_" + name]
        for s in range(states):
            row += [texts.get(s, "")] + [""] * (LANGUAGES - 1)
        sheet.append(row)
    book.save(dst)
    print("%d labels, %d states each -> %s" % (len(labels), states, dst))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
