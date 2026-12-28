"""Loader tests on a local Spark: read, conform, contract checks, file moves, per-file outcomes.

Unity Catalog SQL (three-part names, tags, comments) does not run on local Spark, so the table
steps (ensure_table, write, log) are replaced by recorders here; scripts/smoke.sh covers them on
the real workspace after every dev deploy. Needs pyspark (pip install -e ".[spark]") and Java
17+; skipped otherwise, unless REQUIRE_SPARK is set (CI), where a missing Spark is an error.
"""
import os
import shutil
import subprocess
import time
from pathlib import Path

import pytest


def _spark_missing():
    try:
        import pyspark  # noqa: F401
    except ImportError:
        return "pyspark not installed"
    if not shutil.which("java"):
        return "no java on PATH"
    if subprocess.run(["java", "-version"], capture_output=True).returncode:
        return "java does not run"
    return None


_MISSING = _spark_missing()
if _MISSING:
    if os.environ.get("REQUIRE_SPARK"):
        pytest.fail(f"REQUIRE_SPARK is set but {_MISSING}", pytrace=False)
    pytest.skip(_MISSING, allow_module_level=True)

from pyspark.sql import SparkSession  # noqa: E402

from standard_ingest import loader, readers  # noqa: E402
from standard_ingest.contract import DatasetSpec, load, to_spec  # noqa: E402

FIXTURE = Path(__file__).resolve().parent / "fixtures" / "datasets" / "sales" / "crm_customers" / "contract.odcs.yaml"
HEADER = "customer_id,email,signup_date,lifetime_value"
GOOD = [HEADER, "C-1,a@example.com,2026-01-02,10.50", "C-2,b@example.com,,", "C-3,c@example.com,2026-03-04,0"]


@pytest.fixture(scope="module")
def spark():
    s = (
        SparkSession.builder.master("local[1]")
        .appName("standard-ingest-tests")
        .config("spark.ui.enabled", "false")
        .config("spark.sql.shuffle.partitions", "1")
        .config("spark.sql.ansi.enabled", "true")  # as on serverless
        .getOrCreate()
    )
    yield s
    s.stop()


@pytest.fixture
def spec(tmp_path, monkeypatch):
    """The fixture contract, with its volume moved to a temp folder."""
    monkeypatch.setattr(DatasetSpec, "files_root", property(lambda self: str(tmp_path / "files")))
    s = to_spec(load(FIXTURE), "dev")
    os.makedirs(s.landing_path)
    return s


def land(spec, name, lines):
    path = os.path.join(spec.landing_path, name)
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    return path


def checked(spark, spec, path):
    df, extras = loader.conform(spec, readers.read(spark, spec, path))
    return loader.check(spec, df), df, extras


def rejected(spark, spec, lines):
    with pytest.raises(loader.Rejected) as e:
        checked(spark, spec, land(spec, "f.csv", lines))
    return str(e.value)


def test_good_file_conforms(spark, spec):
    rows, df, extras = checked(spark, spec, land(spec, "good.csv", GOOD))
    assert rows == 3 and extras == []
    types = dict(df.dtypes)
    assert types["signup_date"] == "date" and types["lifetime_value"] == "decimal(12,2)"
    got = {r["customer_id"]: r for r in df.collect()}
    assert str(got["C-1"]["lifetime_value"]) == "10.50"
    assert got["C-2"]["signup_date"] is None  # optional and empty: allowed


def test_bad_type_is_named_not_a_stack_trace(spark, spec):
    msg = rejected(spark, spec, [HEADER, "C-1,a@example.com,not-a-date,1"])
    assert msg == "1 values in signup_date are not date"


def test_bad_decimal(spark, spec):
    assert "values in lifetime_value are not decimal(12,2)" in rejected(spark, spec, [HEADER, "C-1,a@example.com,,lots"])


def test_null_required_and_duplicate_key(spark, spec):
    msg = rejected(spark, spec, [HEADER, "C-1,,,", "C-1,b@example.com,,"])
    assert "1 nulls in required column email" in msg
    assert "primary key (customer_id) is not unique in the file" in msg


def test_extra_column_fails_by_default(spark, spec):
    msg = rejected(spark, spec, [HEADER + ",phone", "C-1,a@example.com,,,555"])
    assert msg == "columns not in the contract: phone (schemaEvolution: fail)"


def test_missing_required_column(spark, spec):
    assert rejected(spark, spec, ["customer_id,signup_date", "C-1,2026-01-01"]) == "missing required columns: email"


def test_missing_optional_column_is_null(spark, spec):
    rows, df, _ = checked(spark, spec, land(spec, "f.csv", ["customer_id,email", "C-1,a@example.com"]))
    assert rows == 1 and df.collect()[0]["lifetime_value"] is None


def test_header_only_file(spark, spec):
    assert rejected(spark, spec, [HEADER]) == "file has no rows"


def test_pending_files_skips_hidden_and_underscore(spec):
    first = land(spec, "b.csv", GOOD)
    time.sleep(0.01)
    second = land(spec, "a.csv", GOOD)
    land(spec, ".partial", GOOD)
    land(spec, "_tmp.csv", GOOD)
    os.makedirs(os.path.join(spec.landing_path, "sub"))
    assert loader.pending_files(spec) == [first, second]  # oldest first, not by name


def test_move_keeps_both_on_name_clash(spec):
    d1 = loader.move(spec, land(spec, "f.csv", GOOD), "rejected", "2026-01-01", "why")
    d2 = loader.move(spec, land(spec, "f.csv", GOOD), "rejected", "2026-01-01", "why again")
    assert d1 != d2 and os.path.exists(d1) and os.path.exists(d2)
    assert Path(d1 + ".reason.txt").read_text() == "why\n"
    assert os.path.dirname(d1) + "/" == spec.outcome_dir("rejected", "2026-01-01")
    assert os.listdir(spec.landing_path) == []


def test_load_dataset_outcomes(spark, spec, monkeypatch):
    calls = []
    monkeypatch.setattr(loader, "ensure_table", lambda spark, spec, extras: calls.append("ensure"))
    monkeypatch.setattr(loader, "write", lambda spark, spec, df, path: calls.append(("write", df.count())))
    monkeypatch.setattr(loader, "log", lambda spark, spec, outcomes: calls.append(("log", outcomes)))
    land(spec, "1_good.csv", GOOD)
    time.sleep(0.01)
    land(spec, "2_bad.csv", [HEADER, "C-1,a@example.com,not-a-date,1"])
    time.sleep(0.01)
    land(spec, "3_garbage.csv", ["\x00\x01"])

    out = loader.load_dataset(spark, spec, "2026-01-01")

    assert [(o.file.rsplit("/", 1)[1], o.status, o.rows) for o in out] == [
        ("1_good.csv", "loaded", 3),
        ("2_bad.csv", "rejected", 0),
        ("3_garbage.csv", "rejected", 0),
    ]
    assert calls[:2] == ["ensure", ("write", 3)] and calls[-1][0] == "log" and len(calls) == 3
    assert os.listdir(spec.landing_path) == []
    assert os.listdir(spec.outcome_dir("archive", "2026-01-01")) == ["1_good.csv"]
    rej = sorted(os.listdir(spec.outcome_dir("rejected", "2026-01-01")))
    assert rej == ["2_bad.csv", "2_bad.csv.reason.txt", "3_garbage.csv", "3_garbage.csv.reason.txt"]


def test_json_reader_reads_values_as_strings(spark, spec, monkeypatch):
    js = DatasetSpec(**{**spec.__dict__, "file_format": "json", "file_options": {}})
    good = land(js, "good.json", ['{"customer_id": "C-1", "email": "a@example.com", "lifetime_value": 10.5}'])
    rows, df, _ = checked(spark, js, good)
    assert rows == 1 and str(df.collect()[0]["lifetime_value"]) == "10.50"
    bad = land(js, "bad.json", ['{"customer_id": "C-1", "email": "a@example.com", "signup_date": "soon"}'])
    with pytest.raises(loader.Rejected, match="1 values in signup_date are not date"):
        checked(spark, js, bad)


def test_pipeline_run_job_raises_on_reject(spark, spec, monkeypatch, tmp_path):
    from standard_ingest import pipeline

    monkeypatch.setattr(loader, "ensure_table", lambda *a: None)
    monkeypatch.setattr(loader, "write", lambda *a: None)
    monkeypatch.setattr(loader, "log", lambda *a: None)
    land(spec, "good.csv", GOOD)
    time.sleep(0.01)
    land(spec, "bad.csv", [HEADER, "C-1,,,"])
    with pytest.raises(RuntimeError, match="1 file\\(s\\) rejected"):
        pipeline.run_job(["--contract", str(FIXTURE), "--env", "dev", "--src", str(tmp_path)])
    land(spec, "good2.csv", GOOD)
    pipeline.run_job(["--contract", str(FIXTURE), "--env", "dev", "--src", str(tmp_path)])  # no reject: no raise
