"""
Rebuild the whole analytics_dw star schema in one command:

    python etl/build_dw.py

Runs sql/dw/01_*.sql ... 07_*.sql in order, stops at the first error,
and prints each script's final check plus its run time.
Prerequisite: raw_staging is loaded (python etl/load_raw_staging.py).
"""
import os
import sys
import time
from pathlib import Path

from dotenv import load_dotenv
from sqlalchemy import create_engine

load_dotenv()
SQL_DIR = Path(__file__).resolve().parent.parent / "sql" / "dw"


def print_result(cursor) -> None:
    """Print the last result set of a script as a small text table."""
    if cursor.description is None:
        return
    headers = [col[0] for col in cursor.description]
    rows = cursor.fetchall()
    widths = [max(len(str(v)) for v in [h] + [r[i] for r in rows]) for i, h in enumerate(headers)]
    line = "  ".join(h.ljust(w) for h, w in zip(headers, widths))
    print("   " + line)
    print("   " + "-" * len(line))
    for row in rows:
        print("   " + "  ".join(str(v).ljust(w) for v, w in zip(row, widths)))


def main() -> int:
    scripts = sorted(SQL_DIR.glob("[0-9][0-9]_*.sql"))
    if not scripts:
        print(f"No scripts found in {SQL_DIR}")
        return 1

    engine = create_engine(os.getenv("DATABASE_URL"))
    conn = engine.raw_connection()
    total_start = time.time()
    try:
        for script in scripts:
            print(f"\n>> {script.name}")
            start = time.time()
            with conn.cursor() as cursor:
                cursor.execute(script.read_text(encoding="utf-8"))
                print_result(cursor)
            conn.commit()
            print(f"   done in {time.time() - start:.1f}s")
    except Exception as exc:
        conn.rollback()
        print(f"\nFAILED in {script.name}: {exc}")
        return 1
    finally:
        conn.close()

    print(f"\nWarehouse rebuilt in {time.time() - total_start:.0f}s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
