"""Load landed files into standard tables, one file at a time, as each contract says.

Runs on Databricks (serverless job). For every contract of a domain, each file waiting in the
dataset's landing folder is checked against the contract, then either written (full / append /
merge) and moved to _archive/, or left out of the table and moved to _rejected/ with the reason
next to it. Every outcome is logged to <catalog>.landing.load_log. See docs/dataset-standard.md.
"""
from __future__ import annotations

import datetime as dt
import os
import shutil
from dataclasses import dataclass

from pyspark.sql import DataFrame, SparkSession
from pyspark.sql import functions as F

from standard_ingest.contract import (
    AUDIT_COLUMNS,
    RESCUE_COLUMN,
    DatasetSpec,
    create_table_sql,
    discover,
    plan_columns,
    sql_quote,
)


@dataclass
class Outcome:
    dataset: str
    file: str
    status: str  # loaded | rejected
    rows: int
    reason: str | None


class Rejected(Exception):
    pass


def pending_files(spec: DatasetSpec) -> list[str]:
    """Files directly in the dataset's landing folder, oldest first. Hidden/_ names are skipped."""
    root = spec.landing_path
    if not os.path.isdir(root):
        return []
    names = [n for n in os.listdir(root) if not n.startswith((".", "_")) and os.path.isfile(os.path.join(root, n))]
    return sorted((os.path.join(root, n) for n in names), key=os.path.getmtime)


def read_raw(spark: SparkSession, spec: DatasetSpec, path: str) -> DataFrame:
    """Read without the contract schema, so type problems can be detected per column."""
    opts = dict(spec.file_options)
    if spec.file_format == "csv":
        opts.setdefault("header", "true")
        opts["inferSchema"] = "false"
    return spark.read.format(spec.file_format).options(**opts).load(path)


def conform(spec: DatasetSpec, raw: DataFrame) -> tuple[DataFrame, list[str]]:
    """Cast to the contract's types and order. Returns (frame, extra columns kept as strings)."""
    plan = plan_columns(spec, raw.columns)
    if plan.reject_reason:
        raise Rejected(plan.reject_reason)
    cols = []
    for c in spec.columns:
        if c.source_name in raw.columns:
            # try_cast: a bad value becomes NULL and check() names the column, where a plain cast
            # under ANSI mode (Spark 4, serverless) aborts the read with a stack trace.
            cols.append(F.expr(f"try_cast(`{c.source_name}` AS {c.physical_type})").alias(c.name))
            cols.append(F.col(f"`{c.source_name}`").isNotNull().alias(f"__raw_{c.name}"))
        else:
            cols.append(F.lit(None).cast(c.physical_type).alias(c.name))
            cols.append(F.lit(False).alias(f"__raw_{c.name}"))
    extras: list[str] = []
    if plan.extra and spec.schema_evolution == "rescue":
        cols.append(F.to_json(F.struct(*[F.col(f"`{e}`").cast("string").alias(e) for e in plan.extra])).alias(RESCUE_COLUMN))
    elif plan.extra and spec.schema_evolution == "addNewColumns":
        extras = list(plan.extra)
        cols += [F.col(f"`{e}`").cast("string").alias(e) for e in extras]
    elif spec.schema_evolution == "rescue":
        cols.append(F.lit(None).cast("string").alias(RESCUE_COLUMN))
    return raw.select(*cols), extras


def check(spec: DatasetSpec, df: DataFrame) -> int:
    """Contract checks in one pass: rows > 0, types cast cleanly, required not null, key unique."""
    aggs = [F.count(F.lit(1)).alias("rows")]
    for c in spec.columns:
        aggs.append(F.sum(F.when(F.col(f"__raw_{c.name}") & F.col(c.name).isNull(), 1).otherwise(0)).alias(f"bad_{c.name}"))
        if c.required:
            aggs.append(F.sum(F.when(F.col(c.name).isNull(), 1).otherwise(0)).alias(f"null_{c.name}"))
    stats = df.agg(*aggs).collect()[0].asDict()
    rows = stats["rows"]
    problems = []
    if rows == 0:
        problems.append("file has no rows")
    for c in spec.columns:
        if stats[f"bad_{c.name}"]:
            problems.append(f"{stats[f'bad_{c.name}']} values in {c.name} are not {c.physical_type}")
        if c.required and stats[f"null_{c.name}"]:
            problems.append(f"{stats[f'null_{c.name}']} nulls in required column {c.name}")
    if spec.primary_key and rows:
        dupes = df.groupBy(*spec.primary_key).count().filter("count > 1").limit(1).count()
        if dupes:
            problems.append(f"primary key ({', '.join(spec.primary_key)}) is not unique in the file")
    if problems:
        raise Rejected("; ".join(problems))
    return rows


def ensure_table(spark: SparkSession, spec: DatasetSpec, extras: list[str]) -> None:
    """Create the table on first load; on a new contract version, sync comments, tags, columns."""
    exists = spark.catalog.tableExists(spec.table)
    if exists:
        props = {r["key"]: r["value"] for r in spark.sql(f"SHOW TBLPROPERTIES {spec.table}").collect()}
        current = props.get("contract.version")
        have = {f.name for f in spark.table(spec.table).schema.fields}
    else:
        spark.sql(create_table_sql(spec))
        current, have = None, {f.name for f in spark.table(spec.table).schema.fields}
    new_cols = [c for c in spec.columns if c.name not in have]
    if new_cols:
        defs = ", ".join(f"`{c.name}` {c.physical_type} COMMENT {sql_quote(c.description)}" for c in new_cols)
        spark.sql(f"ALTER TABLE {spec.table} ADD COLUMNS ({defs})")
    added = [e for e in extras if e not in have]
    if added:
        spark.sql(f"ALTER TABLE {spec.table} ADD COLUMNS ({', '.join(f'`{e}` STRING' for e in added)})")
    if current != spec.version:
        spark.sql(f"COMMENT ON TABLE {spec.table} IS {sql_quote(spec.description)}")
        for c in spec.columns:
            spark.sql(f"ALTER TABLE {spec.table} ALTER COLUMN `{c.name}` COMMENT {sql_quote(c.description)}")
            spark.sql(f"ALTER TABLE {spec.table} ALTER COLUMN `{c.name}` SET TAGS ('classification' = {sql_quote(c.classification)})")
        spark.sql(
            f"ALTER TABLE {spec.table} SET TBLPROPERTIES ('contract.id' = {sql_quote(spec.contract_id)}, "
            f"'contract.version' = {sql_quote(spec.version)})"
        )


def write(spark: SparkSession, spec: DatasetSpec, df: DataFrame, path: str) -> None:
    out = df.drop(*[c for c in df.columns if c.startswith("__raw_")]).withColumn(
        "_source_file", F.lit(path)
    ).withColumn("_loaded_at", F.current_timestamp())
    if spec.load_type == "full":
        out.writeTo(spec.table).overwrite(F.lit(True))
    elif spec.load_type == "append":
        out.writeTo(spec.table).append()
    else:
        from delta.tables import DeltaTable

        cond = " AND ".join(f"t.`{k}` <=> s.`{k}`" for k in spec.primary_key)
        (
            DeltaTable.forName(spark, spec.table).alias("t")
            .merge(out.alias("s"), cond)
            .whenMatchedUpdateAll()
            .whenNotMatchedInsertAll()
            .execute()
        )


def move(spec: DatasetSpec, path: str, outcome: str, load_date: str, reason: str | None = None) -> str:
    dest_dir = spec.outcome_dir(outcome, load_date)
    os.makedirs(dest_dir, exist_ok=True)
    dest = os.path.join(dest_dir, os.path.basename(path))
    if os.path.exists(dest):  # same name landed twice on one day: keep both
        stem = dt.datetime.now(dt.timezone.utc).strftime("%H%M%S%f")
        dest = os.path.join(dest_dir, f"{stem}_{os.path.basename(path)}")
    shutil.move(path, dest)
    if reason:
        with open(dest + ".reason.txt", "w", encoding="utf-8") as f:
            f.write(reason + "\n")
    return dest


def log(spark: SparkSession, spec: DatasetSpec, outcomes: list[Outcome]) -> None:
    if not outcomes:
        return
    table = f"{spec.catalog}.landing.load_log"
    spark.sql(
        f"CREATE TABLE IF NOT EXISTS {table} (dataset STRING, file STRING, status STRING, rows BIGINT, "
        "reason STRING, contract_version STRING, logged_at TIMESTAMP) "
        "COMMENT 'One row per landed file the standard-datasets loader processed'"
    )
    rows = [(o.dataset, o.file, o.status, o.rows, o.reason, spec.version) for o in outcomes]
    spark.createDataFrame(
        rows, "dataset STRING, file STRING, status STRING, rows BIGINT, reason STRING, contract_version STRING"
    ).withColumn("logged_at", F.current_timestamp()).writeTo(table).append()


def load_dataset(spark: SparkSession, spec: DatasetSpec, load_date: str | None = None) -> list[Outcome]:
    load_date = load_date or dt.date.today().isoformat()
    outcomes = []
    for path in pending_files(spec):
        try:
            df, extras = conform(spec, read_raw(spark, spec, path))
            rows = check(spec, df)
        except Rejected as e:
            move(spec, path, "rejected", load_date, str(e))
            outcomes.append(Outcome(spec.name, path, "rejected", 0, str(e)))
            continue
        except Exception as e:  # unreadable file (bad format, encoding): same treatment
            msg = f"could not read the file as {spec.file_format}: {type(e).__name__}: {str(e)[:500]}"
            move(spec, path, "rejected", load_date, msg)
            outcomes.append(Outcome(spec.name, path, "rejected", 0, msg))
            continue
        ensure_table(spark, spec, extras)
        write(spark, spec, df, path)
        move(spec, path, "archive", load_date)
        outcomes.append(Outcome(spec.name, path, "loaded", rows, None))
    log(spark, spec, outcomes)
    return outcomes


def run_domain(spark: SparkSession, contracts_dir: str, env: str) -> list[Outcome]:
    outcomes = []
    for spec in discover(contracts_dir, env):
        outcomes += load_dataset(spark, spec)
    return outcomes


__all__ = ["run_domain", "load_dataset", "Outcome", "AUDIT_COLUMNS"]
