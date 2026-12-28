"""Guards on every loader job in resources/: the settings that keep rejects visible on serverless.

Each was a real failure found on serverless (docs/dataset-standard.md, section 6):
  - a retry, by the job or by serverless auto-optimization, finds the files already moved and
    reports a clean run, hiding the rejects;
  - an explicit pause_status keeps a `personal` (development mode) copy's trigger live, so it
    races the shared job for files.
"""
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).resolve().parent.parent
JOB_FILES = sorted((ROOT / "resources").glob("*.job.yml"))


def jobs():
    for path in JOB_FILES:
        doc = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
        for key, job in (doc.get("resources", {}).get("jobs") or {}).items():
            yield pytest.param(path, key, job, id=f"{path.name}:{key}")


def test_job_files_parse():
    for path in JOB_FILES:
        yaml.safe_load(path.read_text(encoding="utf-8"))


@pytest.mark.parametrize("path,key,job", list(jobs()))
def test_loader_job(path, key, job):
    domain = path.name[: -len(".job.yml")]
    assert "__DOMAIN__" not in path.read_text(encoding="utf-8"), "template placeholder left in"
    assert key == job["name"] == f"standard_{domain}_loader"
    assert (ROOT / "contracts" / domain).is_dir(), f"no contracts/{domain}/ for this job"

    trigger = job["trigger"]
    assert "pause_status" not in trigger, "leave pause_status unset (personal copies must stay paused)"
    assert trigger["file_arrival"]["url"] == f"/Volumes/${{var.env}}_{domain}/landing/files/"
    assert job.get("max_concurrent_runs") == 1

    for task in job["tasks"]:
        assert task.get("max_retries") == 0, f"task {task['task_key']}: max_retries must be 0"
        assert task.get("disable_auto_optimization") is True, (
            f"task {task['task_key']}: serverless auto-optimization retries hide rejects"
        )
        params = task["spark_python_task"]["parameters"]
        assert params[params.index("--contracts") + 1].endswith(f"/contracts/{domain}")
        assert params[params.index("--env") + 1] == "${var.env}"
