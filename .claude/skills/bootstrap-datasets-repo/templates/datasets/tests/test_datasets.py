"""Guards on every deployed dataset folder, datasets/<domain>/<table>/ (docs/dataset-standard.md).

- pipeline.py is the shared entrypoint, byte for byte (templates/dataset/pipeline.py): no
  dataset carries its own logic.
- job.yml is templates/dataset/job.yml filled in for this dataset, so every job keeps the
  settings that keep rejects visible on serverless (each was a real failure):
    a retry, by the job or by serverless auto-optimization, finds the files already moved and
    reports a clean run, hiding the rejects;
    an explicit pause_status keeps a `personal` (development mode) copy's trigger live, so it
    races the shared job for files.
- smoke/ holds only loaded/ and rejected/ fixtures (scripts/smoke.sh).
"""
from pathlib import Path

import pytest
import yaml

from standard_ingest.contract import CONTRACT_FILE, JOB_FILE, PIPELINE_FILE, load
from standard_ingest.pipeline import run

ROOT = Path(__file__).resolve().parent.parent
TEMPLATES = ROOT / "templates" / "dataset"
DEPLOYED = sorted(p.parent for p in (ROOT / "datasets").glob(f"*/*/{JOB_FILE}"))


def render_job(contract: dict) -> str:
    source = contract["dataProduct"]
    values = {
        "domain": contract["domain"],
        "table": contract["name"],
        "source": source,
        "dataset": contract["name"][len(source) + 1:],
    }
    text = (TEMPLATES / JOB_FILE).read_text(encoding="utf-8")
    for k, v in values.items():
        text = text.replace("{{" + k + "}}", v)
    return text


@pytest.mark.parametrize("folder", DEPLOYED, ids=lambda p: f"{p.parent.name}/{p.name}")
def test_pipeline_is_the_shared_entrypoint(folder):
    assert (folder / PIPELINE_FILE).read_bytes() == (TEMPLATES / PIPELINE_FILE).read_bytes(), (
        "pipeline.py must stay identical to templates/dataset/pipeline.py; loading logic belongs "
        "in src/standard_ingest/ (a contract option), not in one dataset"
    )


@pytest.mark.parametrize("folder", DEPLOYED, ids=lambda p: f"{p.parent.name}/{p.name}")
def test_job_is_the_template_for_this_dataset(folder):
    contract = load(folder / CONTRACT_FILE)
    text = (folder / JOB_FILE).read_text(encoding="utf-8")
    assert text == render_job(contract), "job.yml must be templates/dataset/job.yml for this dataset"


def test_template_job_keeps_the_serverless_settings():
    doc = yaml.safe_load(render_job({"domain": "sales", "name": "crm_customers", "dataProduct": "crm"}))
    (key, job), = doc["resources"]["jobs"].items()
    assert key == job["name"] == "standard_sales_crm_customers_loader"
    assert "pause_status" not in job["trigger"], "leave pause_status unset (personal copies must stay paused)"
    assert job["trigger"]["file_arrival"]["url"] == "/Volumes/${var.env}_sales/landing/files/crm/customers/"
    assert job["max_concurrent_runs"] == 1
    (task,) = job["tasks"]
    assert task["max_retries"] == 0, "no retries: a retry hides rejects"
    assert task["disable_auto_optimization"] is True, "serverless auto-optimization retries hide rejects"
    assert task["spark_python_task"]["python_file"] == PIPELINE_FILE
    params = task["spark_python_task"]["parameters"]
    assert params[params.index("--contract") + 1].endswith("/datasets/sales/crm_customers/contract.odcs.yaml")
    assert params[params.index("--env") + 1] == "${var.env}"


@pytest.mark.parametrize("folder", sorted(p.parent for p in (ROOT / "datasets").glob("*/*/smoke")),
                         ids=lambda p: f"{p.parent.name}/{p.name}")
def test_smoke_fixtures_layout(folder):
    kinds = {p.name for p in (folder / "smoke").iterdir() if not p.name.startswith(".")}
    assert kinds <= {"loaded", "rejected"}, f"smoke/ holds only loaded/ and rejected/, found {sorted(kinds)}"


def test_retired_contract_loads_nothing(tmp_path):
    fixture = ROOT / "tests" / "fixtures" / "datasets" / "sales" / "crm_customers" / CONTRACT_FILE
    retired = tmp_path / CONTRACT_FILE
    retired.write_text(fixture.read_text().replace("status: draft", "status: retired"))
    assert run(None, retired, "dev") == []
