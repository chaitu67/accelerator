"""Unit tests for the contract rules (no Spark needed)."""
import copy
import subprocess
import sys
from pathlib import Path

import pytest

from standard_ingest.contract import create_table_sql, discover, load, plan_columns, schema_errors, to_spec, validate

HERE = Path(__file__).resolve().parent
FIXTURES = HERE / "fixtures" / "datasets"
FIXTURE = FIXTURES / "sales" / "crm_customers" / "contract.odcs.yaml"


@pytest.fixture
def doc():
    return load(FIXTURE)


def set_cp(d, prop, value):
    for item in d["customProperties"]:
        if item["property"] == prop:
            item["value"] = value
            return d
    d["customProperties"].append({"property": prop, "value": value})
    return d


def test_fixture_is_valid(doc):
    assert validate(doc) == []


def test_fixture_matches_the_published_odcs_schema(doc):
    assert schema_errors(doc) == []


def test_schema_check_catches_what_odcs_forbids(doc):
    d = copy.deepcopy(doc)
    d["schema"][0]["properties"][0]["notAField"] = 1
    d["servers"][0].pop("catalog")
    errs = schema_errors(d)
    assert errs and all(e.startswith("ODCS schema:") for e in errs)


def test_legacy_team_list_is_accepted(doc):
    d = copy.deepcopy(doc)
    d["team"] = d["team"]["members"]
    assert validate(d) == []


def test_source_column_maps_a_file_header(doc):
    d = copy.deepcopy(doc)
    d["schema"][0]["properties"][2]["customProperties"] = [{"property": "sourceColumn", "value": "Signup Date"}]
    s = to_spec(d, "dev")
    assert s.columns[2].name == "signup_date" and s.columns[2].source_name == "Signup Date"
    assert plan_columns(s, ["customer_id", "email", "Signup Date"]).reject_reason is None
    assert "signup_date" in plan_columns(s, ["customer_id", "email", "signup_date"]).extra


def test_spec_derives_names_and_paths(doc):
    s = to_spec(doc, "dev")
    assert s.table == "dev_sales.standard.crm_customers"
    assert s.landing_path == "/Volumes/dev_sales/landing/files/crm/customers/"
    assert s.outcome_dir("archive", "2026-12-28") == "/Volumes/dev_sales/landing/files/_archive/crm/customers/2026-12-28/"
    assert s.primary_key == ("customer_id",)
    assert s.load_type == "merge" and s.file_options["header"] == "true"
    assert to_spec(doc, "prod").table == "prod_sales.standard.crm_customers"


@pytest.mark.parametrize(
    "mutate, expected",
    [
        (lambda d: d.pop("id"), "id must be a UUID"),
        (lambda d: d.update(name="customers"), "name must be <source>_<dataset>"),
        (lambda d: d.update(version="1.0"), "version must be semantic"),
        (lambda d: d["description"].pop("limitations"), "description.limitations"),
        (lambda d: d["schema"][0].update(physicalName="crm_customers"), "physicalName"),
        (lambda d: d["schema"][0]["properties"][1].update(classification="secret"), "classification"),
        (lambda d: d["schema"][0]["properties"][1].update(physicalType="varchar"), "physicalType"),
        (lambda d: d["schema"][0]["properties"][0].update(required=False), "primary key column must be required"),
        (lambda d: d["servers"][0].update(catalog="sales"), "catalog must be <env>_<domain>"),
        (lambda d: d.update(team={"members": [{"username": "x", "role": "owner"}]}), "owner and a steward"),
        (lambda d: d["schema"][0]["properties"][1].update(logicalType="text"), "logicalType must be one of"),
        (lambda d: d["roles"].append({"role": "sales_readers"}), "acl_<env>_sales_"),
        (lambda d: d.update(slaProperties=[]), "frequency and latency"),
        (lambda d: set_cp(d, "loadType", "upsert"), "loadType"),
        (lambda d: set_cp(d, "fileFormat", "xlsx"), "fileFormat"),
        (lambda d: set_cp(d, "landingPath", "/Volumes/dev_sales/landing/files/crm/customers/"), "landingPath"),
    ],
)
def test_rule_violations_are_reported(doc, mutate, expected):
    d = copy.deepcopy(doc)
    mutate(d)
    errs = validate(d)
    assert any(expected in e for e in errs), errs


def test_merge_needs_a_primary_key(doc):
    d = copy.deepcopy(doc)
    for p in d["schema"][0]["properties"]:
        p["primaryKey"] = False
        p.pop("primaryKeyPosition", None)
    assert any("merge needs primaryKey" in e for e in validate(d))
    set_cp(d, "loadType", "append")
    assert validate(d) == []


def test_invalid_contract_cannot_become_a_spec(doc):
    doc["kind"] = "Other"
    with pytest.raises(ValueError, match="kind must be DataContract"):
        to_spec(doc, "dev")


def test_column_plan(doc):
    s = to_spec(doc, "dev")
    ok = plan_columns(s, ["customer_id", "email", "signup_date"])
    assert ok.reject_reason is None and ok.missing_optional == ("lifetime_value",)
    assert "missing required columns: email" in plan_columns(s, ["customer_id"]).reject_reason
    extra = plan_columns(s, ["customer_id", "email", "phone"])
    assert extra.extra == ("phone",) and "schemaEvolution: fail" in extra.reject_reason
    tolerant = to_spec(set_cp(copy.deepcopy(doc), "schemaEvolution", "rescue"), "dev")
    assert plan_columns(tolerant, ["customer_id", "email", "phone"]).reject_reason is None


def test_create_table_sql(doc):
    sql = create_table_sql(to_spec(doc, "dev"))
    assert sql.startswith("CREATE TABLE IF NOT EXISTS dev_sales.standard.crm_customers")
    assert "`customer_id` string NOT NULL COMMENT 'CRM customer identifier.'" in sql
    assert "`lifetime_value` decimal(12,2) COMMENT" in sql
    assert "'contract.version' = '1.0.0'" in sql and "`_loaded_at` TIMESTAMP" in sql


def put(root, domain, table, text):
    folder = root / domain / table
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "contract.odcs.yaml").write_text(text)
    return folder


def test_discover_skips_retired(tmp_path):
    put(tmp_path, "sales", "crm_customers", FIXTURE.read_text())
    assert [s.name for s in discover(tmp_path, "dev")] == ["crm_customers"]
    put(tmp_path, "sales", "crm_customers", FIXTURE.read_text().replace("status: draft", "status: retired"))
    assert discover(tmp_path, "dev") == []


def check(root):
    script = HERE.parent / "scripts" / "check_contracts.py"
    return subprocess.run([sys.executable, str(script), str(root)], capture_output=True, text=True)


def test_check_contracts_passes_fixture():
    r = check(FIXTURES)
    assert r.returncode == 0, r.stdout


@pytest.mark.parametrize(
    "arrange, expected",
    [
        (lambda root: put(root, "finance", "crm_customers", FIXTURE.read_text()), "not the contract's domain"),
        (lambda root: put(root, "sales", "customers", FIXTURE.read_text()), "not the contract's name (the table)"),
        (lambda root: (root / "sales" / "crm_orders").mkdir(parents=True), "no contract.odcs.yaml"),
        (
            lambda root: (put(root, "sales", "crm_customers", FIXTURE.read_text()) / "job.yml").write_text("{}"),
            "pipeline.py and job.yml come together",
        ),
        (
            lambda root: (put(root, "sales", "crm_customers", FIXTURE.read_text()).parent / "crm_customers.odcs.yaml")
            .write_text(FIXTURE.read_text()),
            "contracts live only at <domain>/<table>/contract.odcs.yaml",
        ),
    ],
    ids=["wrong-domain-folder", "wrong-table-folder", "no-contract", "job-without-pipeline", "stray-contract"],
)
def test_check_contracts_layout(tmp_path, arrange, expected):
    arrange(tmp_path)
    r = check(tmp_path)
    assert r.returncode == 1 and expected in r.stdout, r.stdout
