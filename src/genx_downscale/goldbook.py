"""In-service dates of NY generators from the NYISO Gold Book, for retiring the gas fleet by age (gas.py).

Reads the text of the Gold Book PDF as `pdftotext -layout` writes it and takes every row of Table III-2 (III-2a,
market generators, and III-2b, non-market generators) that has a zone, a PTID, a county and state code and an
in-service date (YYYY-MM-DD). Writes one row per unit: zone, PTID, station-unit name, in-service date.

The Gold Book lists units deactivated since the previous edition for one year only, so units retired earlier are
missing; gas.py treats a gas unit without a date as the oldest.

Example (2026 Gold Book, https://www.nyiso.com/load-capacity-data-report-gold-book-):
  pdftotext -layout 2026-Gold-Book-Public.pdf goldbook.txt
  python -m genx_downscale.goldbook goldbook.txt --out src/genx_downscale/data/goldbook_2026_in_service.csv
"""
import argparse
import re

import pandas as pd

# <owner> <station unit> <zone> <PTID> <town> <county> <state> <YYYY-MM-DD>
ROW = re.compile(r"^\s*(?P<head>.+?)\s{2,}(?P<zone>[A-K])\s+(?P<ptid>\d{3,6})\s+(?P<town>.+?)\s+(?P<cnty>\d{3})\s+"
                 r"(?P<st>\d{2})\s+(?P<date>\d{4}-\d{2}-\d{2})\s")


def parse(text):
    rows = []
    for line in text.splitlines():
        m = ROW.match(line)
        if not m:
            continue
        # owner and station-unit name are separated by a run of spaces; the name is the last field
        name = re.split(r"\s{2,}", m["head"].strip())[-1]
        rows.append(dict(zone=m["zone"], PTID=int(m["ptid"]), goldbook_name=name, in_service=m["date"]))
    return pd.DataFrame(rows)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("text", help="pdftotext -layout output of the Gold Book")
    ap.add_argument("--out", required=True)
    a = ap.parse_args(argv)
    with open(a.text, encoding="utf-8") as f:
        df = parse(f.read())
    df.to_csv(a.out, index=False)
    print(f"wrote {a.out}: {len(df)} units, {df.PTID.nunique()} PTIDs")


if __name__ == "__main__":
    main()
