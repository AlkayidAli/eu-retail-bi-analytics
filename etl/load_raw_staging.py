import os
import io
import pandas as pd
from sqlalchemy import create_engine
from dotenv import load_dotenv

load_dotenv()
engine = create_engine(os.getenv("DATABASE_URL"))

RAW_DIR = "data/raw"
CUTOFF_DATE = "2019-09-22"  # Full 12 months (includes Q4 holidays & Jan sales)


def copy_chunk_to_postgres(df: pd.DataFrame, table_name: str, is_first: bool, schema: str = "raw_staging"):
    """Creates table on first chunk, then streams subsequent chunks via COPY."""
    if is_first:
        df.head(0).to_sql(table_name, engine, schema=schema, if_exists="replace", index=False)

    buffer = io.StringIO()
    df.to_csv(buffer, index=False, header=False)
    buffer.seek(0)

    raw_conn = engine.raw_connection()
    try:
        with raw_conn.cursor() as cursor:
            cursor.copy_expert(
                f"COPY {schema}.{table_name} FROM STDIN WITH (FORMAT CSV)",
                buffer,
            )
        raw_conn.commit()
    finally:
        raw_conn.close()


def main():
    print("1/3 Loading articles...")
    articles = pd.read_csv(f"{RAW_DIR}/articles.csv", dtype={"article_id": str})
    copy_chunk_to_postgres(articles, "articles", is_first=True)
    print(f"   -> Loaded {len(articles):,} articles.")

    print("2/3 Loading customers...")
    customers = pd.read_csv(f"{RAW_DIR}/customers.csv", dtype={"customer_id": str})
    copy_chunk_to_postgres(customers, "customers", is_first=True)
    print(f"   -> Loaded {len(customers):,} customers.")

    print(f"3/3 Streaming 12 months of transactions (>= {CUTOFF_DATE})...")
    total_loaded = 0
    first_chunk = True

    for chunk in pd.read_csv(
        f"{RAW_DIR}/transactions_train.csv",
        dtype={"customer_id": str, "article_id": str},
        chunksize=500_000,
    ):
        recent = chunk[chunk["t_dat"] >= CUTOFF_DATE]
        if not recent.empty:
            copy_chunk_to_postgres(recent, "transactions", is_first=first_chunk)
            first_chunk = False
            total_loaded += len(recent)
            print(f"   ... {total_loaded:,} rows loaded so far")

    print(f"Done! Total 12-month transactions in raw_staging: {total_loaded:,}")


if __name__ == "__main__":
    main()