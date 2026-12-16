"""Make the EasyBuilder Pro Event (Alarm) Log import file from docs/alarms.csv.

The CODESYS V3 driver cannot read one bit of a WORD tag, so the HMI copies the alarm
words GVL_HMI.Alarm.active[0..7] into local words LW-3000..3007 (a Data Transfer object
in the project). Alarm n is then local bit LW_Bit 3000+(n/16), bit n MOD 16.

The file is built from hmi/ebpro/event_log_template.xls, a real EBPro export with one
event, so every column EBPro expects is there. Import in EBPro: Data/History > Event
(Alarm) Log > Import.

Usage: python3 tools/hmi_event_log.py docs/alarms.csv hmi/ebpro/event_log_template.xls out.xls
"""
import csv
import sys

import xlrd
import xlwt

ALARM_WORD_LW = 3000  # first local word that holds a copy of Alarm.active[0]

# alarm severity -> (EBPro category, priority). Category names are set in EBPro.
SEVERITY = {
    "WARNING": ("0: Category 0", "Low"),
    "START_INHIBIT": ("1: Category 1", "Low"),
    "HOLD": ("2: Category 2", "Middle"),
    "ABORT": ("3: Category 3", "High"),
}


def main(alarms_csv, template, dst):
    sheet = xlrd.open_workbook(template).sheet_by_index(0)
    version_row = sheet.row_values(0)
    header = sheet.row_values(1)
    example = sheet.row_values(2)
    col = {name: i for i, name in reversed(list(enumerate(header)))}  # first column of each name

    book = xlwt.Workbook()
    out = book.add_sheet("Event")
    for c, v in enumerate(version_row):
        out.write(0, c, v)
    for c, v in enumerate(header):
        out.write(1, c, v)

    rows = list(csv.DictReader(open(alarms_csv, newline="", encoding="utf-8")))
    for r, alarm in enumerate(rows, start=2):
        number = int(alarm["number"])
        word, bit = ALARM_WORD_LW + number // 16, number % 16
        address = "%05d%02d" % (word, bit)
        category, priority = SEVERITY[alarm["severity"]]
        values = list(example)
        values[col["Category"]] = category
        values[col["Priority"]] = priority
        values[col["Address (Read)"]] = address
        values[col["Address (Condition)"]] = address
        values[col["Content"]] = "%02d %s. Check: %s" % (number, alarm["text"], alarm["check"])
        values[col["Label Name"]] = ""
        values[col["Font"]] = "Arial"
        for c, v in enumerate(values):
            out.write(r, c, v)
    book.save(dst)
    print("%d events -> %s" % (len(rows), dst))


if __name__ == "__main__":
    main(*sys.argv[1:4])
