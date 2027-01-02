"""
Train the final churn model and score all current customers.

    python ml/score_customers.py

1. Trains XGBoost on analytics_dw.churn_features (labelled snapshot, cutoff 2020-06-24),
   with early stopping on a 10% validation split.
2. Computes features as of SCORE_DATE with analytics_dw.customer_features().
3. Writes churn probability, risk band and revenue at risk to
   analytics_dw.fact_customer_predictions.

Prerequisites: warehouse built (etl/build_dw.py) and sql/churn/02_customer_features.sql run.
"""
import io
import os
import time
from pathlib import Path

import numpy as np
import pandas as pd
from dotenv import load_dotenv
from sklearn.compose import ColumnTransformer
from sklearn.metrics import roc_auc_score
from sklearn.model_selection import train_test_split
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder
from sqlalchemy import create_engine, text
from xgboost import XGBClassifier

ROOT = Path(__file__).resolve().parent.parent
SCORE_DATE = "2020-09-23"                 # day after the last transaction
MODEL_VERSION = "xgb-v1-train-cutoff-2020-06-24"
RANDOM_STATE = 42

NUMERIC_FEATURES = [
    "recency_days", "frequency_visits", "monetary_spend",
    "avg_spend_per_visit", "avg_unit_price", "n_articles", "n_product_groups", "max_line_qty",
    "tenure_days", "avg_gap_days", "recency_ratio",
    "online_share", "sale_period_share", "discount_share",
    "visits_last_30d", "visits_last_90d", "spend_last_90d", "spend_prev_90d",
]
BINARY_FEATURES = ["is_one_time_buyer", "is_fashion_news", "is_active_comm"]
CATEGORICAL_FEATURES = ["age_band", "club_status", "news_preference"]
FEATURES = NUMERIC_FEATURES + BINARY_FEATURES + CATEGORICAL_FEATURES

XGB_PARAMS = dict(
    n_estimators=2000, learning_rate=0.05, max_depth=6, subsample=0.8,
    colsample_bytree=0.8, min_child_weight=50, tree_method="hist",
    eval_metric="auc", early_stopping_rounds=50, n_jobs=-1, random_state=RANDOM_STATE,
)


def prepare(df: pd.DataFrame) -> pd.DataFrame:
    """Numeric columns to float (PostgreSQL NUMERIC arrives as Decimal), flags to 0/1."""
    X = df[FEATURES].copy()
    for col in NUMERIC_FEATURES:
        X[col] = pd.to_numeric(X[col]).astype(float)
    X[BINARY_FEATURES] = X[BINARY_FEATURES].astype(int)
    return X


def train(engine) -> Pipeline:
    df = pd.read_sql("SELECT * FROM analytics_dw.churn_features", engine)
    X, y = prepare(df), df["label_churned"].astype(int)
    X_tr, X_val, y_tr, y_val = train_test_split(
        X, y, test_size=0.1, stratify=y, random_state=RANDOM_STATE)

    prep = ColumnTransformer([
        ("num", "passthrough", NUMERIC_FEATURES + BINARY_FEATURES),
        ("cat", OneHotEncoder(handle_unknown="ignore", sparse_output=False), CATEGORICAL_FEATURES),
    ]).fit(X_tr)
    model = XGBClassifier(**XGB_PARAMS)
    model.fit(prep.transform(X_tr), y_tr, eval_set=[(prep.transform(X_val), y_val)], verbose=False)

    val_auc = roc_auc_score(y_val, model.predict_proba(prep.transform(X_val))[:, 1])
    print(f"   trained on {len(X_tr):,} customers, {model.best_iteration} trees, validation AUC {val_auc:.3f}")
    return Pipeline([("prep", prep), ("model", model)])


def score(engine, pipe: Pipeline) -> pd.DataFrame:
    df = pd.read_sql(
        text("SELECT * FROM analytics_dw.customer_features(CAST(:d AS date))"),
        engine, params={"d": SCORE_DATE})
    p = pipe.predict_proba(prepare(df))[:, 1]

    monetary = pd.to_numeric(df["monetary_spend"]).astype(float)
    tenure = df["tenure_days"].astype(float).clip(lower=90)   # avoid inflating brand-new customers
    expected_90d = monetary / tenure * 90

    out = pd.DataFrame({
        "customer_key": df["customer_key"].astype(int),
        "scored_as_of": SCORE_DATE,
        "churn_probability": p.round(4),
        "risk_decile": pd.qcut(pd.Series(p).rank(method="first", ascending=False),
                               10, labels=range(1, 11)).astype(int),
        "risk_band": np.select([p >= 0.70, p >= 0.40], ["High", "Medium"], default="Low"),
        "expected_90d_spend": expected_90d.round(2),
        "revenue_at_risk": (p * expected_90d).round(2),
        "model_version": MODEL_VERSION,
    })
    print(f"   scored {len(out):,} customers as of {SCORE_DATE}")
    return out


def write(engine, preds: pd.DataFrame) -> None:
    ddl = (ROOT / "sql" / "churn" / "03_fact_customer_predictions.sql").read_text(encoding="utf-8")
    buffer = io.StringIO()
    preds.to_csv(buffer, index=False, header=False)
    buffer.seek(0)

    conn = engine.raw_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(ddl)
            cur.copy_expert(
                f"COPY analytics_dw.fact_customer_predictions ({', '.join(preds.columns)}) "
                "FROM STDIN WITH (FORMAT CSV)", buffer)
            cur.execute("""
                ALTER TABLE analytics_dw.fact_customer_predictions
                    ADD CONSTRAINT pk_fact_customer_predictions PRIMARY KEY (customer_key),
                    ADD CONSTRAINT fk_pred_customer FOREIGN KEY (customer_key)
                        REFERENCES analytics_dw.dim_customer (customer_key);
                ANALYZE analytics_dw.fact_customer_predictions;
            """)
        conn.commit()
    finally:
        conn.close()
    print("   written to analytics_dw.fact_customer_predictions")


def summary(preds: pd.DataFrame) -> None:
    bands = (preds.groupby("risk_band")
                  .agg(customers=("customer_key", "size"),
                       avg_probability=("churn_probability", "mean"),
                       revenue_at_risk=("revenue_at_risk", "sum"))
                  .reindex(["High", "Medium", "Low"]))
    bands["share_of_revenue_at_risk"] = bands["revenue_at_risk"] / bands["revenue_at_risk"].sum()
    print("\n" + bands.round(3).to_string())
    print(f"\nTotal revenue at risk (next 90 days, price x 590): {preds['revenue_at_risk'].sum():,.0f}")


def main() -> None:
    load_dotenv(ROOT / ".env")
    engine = create_engine(os.getenv("DATABASE_URL"))
    start = time.time()
    print("1/3 Training final model...")
    pipe = train(engine)
    print("2/3 Scoring current customers...")
    preds = score(engine, pipe)
    print("3/3 Writing predictions...")
    write(engine, preds)
    summary(preds)
    print(f"\nDone in {time.time() - start:.0f}s")


if __name__ == "__main__":
    main()
