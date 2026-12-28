"""Read an ODCS v3 contract for a standard dataset and turn it into a load spec.

Pure Python (no Spark), so CI can test it. The rules are docs/dataset-standard.md:
mandatory fields (section 3), load settings (customProperties) and load types (section 4).
Contracts are written in ODCS v3.2.0 (the pinned version, schema/odcs-json-schema-v3.2.0.json);
schema_errors() checks a contract against that published JSON schema, validate() against the
standard's own rules.
"""
from __future__ import annotations

import re
import uuid
from dataclasses import dataclass, field
from pathlib import Path

import yaml

LOAD_TYPES = ("full", "append", "merge")
FILE_FORMATS = ("csv", "json", "parquet")
SCHEMA_EVOLUTION = ("fail", "addNewColumns", "rescue")
CLASSIFICATIONS = ("public", "internal", "confidential", "restricted")
STATUSES = ("draft", "active", "deprecated", "retired")
ROLE_SUFFIXES = ("reader", "writer", "owner")
SNAKE = re.compile(r"^[a-z][a-z0-9]*(_[a-z0-9]+)*$")
ODCS_VERSION = "v3.2.0"
LOGICAL_TYPES = ("string", "date", "timestamp", "time", "number", "integer", "object", "array", "boolean")
SCHEMA_FILE = Path(__file__).resolve().parents[2] / "schema" / f"odcs-json-schema-{ODCS_VERSION}.json"
SEMVER = re.compile(r"^\d+\.\d+\.\d+$")
# Spark SQL types a column's physicalType may use.
PHYSICAL_TYPE = re.compile(
    r"^(string|boolean|tinyint|smallint|int|bigint|float|double|date|timestamp|timestamp_ntz"
    r"|binary|decimal\(\d+,\s*\d+\))$"
)
ENV_TOKEN = "${env}"
# A dataset's folder: datasets/<domain>/<table>/, holding these files (docs/dataset-standard.md, section 2).
CONTRACT_FILE = "contract.odcs.yaml"
PIPELINE_FILE = "pipeline.py"
JOB_FILE = "job.yml"
AUDIT_COLUMNS = ("_source_file", "_loaded_at")
RESCUE_COLUMN = "_rescued_data"


@dataclass(frozen=True)
class Column:
    name: str  # the table column
    source_name: str  # the column in the landed file (customProperties sourceColumn, else name)
    physical_type: str
    required: bool
    primary_key_position: int | None
    classification: str
    description: str


@dataclass(frozen=True)
class DatasetSpec:
    contract_id: str
    name: str  # <source>_<dataset>
    version: str
    domain: str
    source: str
    dataset: str
    env: str
    description: str
    columns: tuple[Column, ...]
    load_type: str
    file_format: str
    file_options: dict = field(default_factory=dict)
    schema_evolution: str = "fail"

    @property
    def catalog(self) -> str:
        return f"{self.env}_{self.domain}"

    @property
    def table(self) -> str:
        return f"{self.catalog}.standard.{self.name}"

    @property
    def files_root(self) -> str:
        return f"/Volumes/{self.catalog}/landing/files"

    @property
    def landing_path(self) -> str:
        return f"{self.files_root}/{self.source}/{self.dataset}/"

    def outcome_dir(self, outcome: str, load_date: str) -> str:
        """Where a processed file goes: outcome is 'archive' or 'rejected'."""
        return f"{self.files_root}/_{outcome}/{self.source}/{self.dataset}/{load_date}/"

    @property
    def primary_key(self) -> tuple[str, ...]:
        keyed = [c for c in self.columns if c.primary_key_position is not None]
        return tuple(c.name for c in sorted(keyed, key=lambda c: c.primary_key_position))

    @property
    def column_names(self) -> tuple[str, ...]:
        return tuple(c.name for c in self.columns)

    @property
    def source_names(self) -> tuple[str, ...]:
        return tuple(c.source_name for c in self.columns)


def conventional_landing_path(domain: str, source: str, dataset: str) -> str:
    return f"/Volumes/{ENV_TOKEN}_{domain}/landing/files/{source}/{dataset}/"


def load(path: str | Path) -> dict:
    with open(path, encoding="utf-8") as f:
        doc = yaml.safe_load(f)
    if not isinstance(doc, dict):
        raise ValueError(f"{path}: not a YAML mapping")
    return doc


def custom_properties(node: dict) -> dict:
    """ODCS customProperties is a list of {property, value}; return it as a dict."""
    out = {}
    for item in node.get("customProperties") or []:
        if isinstance(item, dict) and "property" in item:
            out[item["property"]] = item.get("value")
    return out


def team_members(doc: dict) -> list[dict]:
    """ODCS v3.1+ team is {name, members: [...]}; v3.0 used a bare list (still accepted)."""
    team = doc.get("team")
    if isinstance(team, dict):
        team = team.get("members")
    return [m for m in team or [] if isinstance(m, dict)]


def schema_errors(doc: dict) -> list[str]:
    """Errors against the published ODCS JSON schema. Needs the jsonschema package."""
    import json

    import jsonschema

    schema = json.loads(SCHEMA_FILE.read_text(encoding="utf-8"))
    validator = jsonschema.validators.validator_for(schema)(schema)
    out = []
    for e in sorted(validator.iter_errors(doc), key=lambda e: list(e.absolute_path)):
        where = "/".join(str(p) for p in e.absolute_path) or "(root)"
        out.append(f"ODCS schema: {where}: {e.message[:300]}")
    return out


def validate(doc: dict) -> list[str]:
    """Every rule in docs/dataset-standard.md section 3 the loader relies on. [] means valid."""
    errs: list[str] = []

    def need(cond, msg):
        if not cond:
            errs.append(msg)
        return cond

    need(str(doc.get("apiVersion", "")).startswith("v3."), "apiVersion must be an ODCS v3.x version")
    need(doc.get("kind") == "DataContract", "kind must be DataContract")
    try:
        uuid.UUID(str(doc.get("id")))
    except ValueError:
        errs.append("id must be a UUID")
    name, domain, source = doc.get("name"), doc.get("domain"), doc.get("dataProduct")
    need(isinstance(domain, str) and SNAKE.match(domain or ""), "domain must be lower snake case")
    need(isinstance(source, str) and SNAKE.match(source or ""), "dataProduct (the source) must be lower snake case")
    name_ok = need(
        isinstance(name, str) and isinstance(source, str) and SNAKE.match(name or "")
        and name.startswith(f"{source}_") and len(name) > len(source) + 1,
        "name must be <source>_<dataset> (lower snake case, source = dataProduct)",
    )
    need(SEMVER.match(str(doc.get("version", ""))), "version must be semantic (MAJOR.MINOR.PATCH)")
    need(doc.get("status") in STATUSES, f"status must be one of {', '.join(STATUSES)}")
    desc = doc.get("description") or {}
    for k in ("purpose", "usage", "limitations"):
        need(isinstance(desc, dict) and desc.get(k), f"description.{k} is required")

    schema = doc.get("schema") or []
    if need(isinstance(schema, list) and len(schema) == 1, "schema must hold exactly one object"):
        obj = schema[0]
        if name_ok:
            need(obj.get("name") == name, "schema[0].name must equal name")
            need(obj.get("physicalName") == f"standard.{name}", "schema[0].physicalName must be standard.<name>")
        need(obj.get("physicalType") == "table", "schema[0].physicalType must be table")
        props = obj.get("properties") or []
        need(props, "schema[0].properties must list the columns")
        seen, pk_positions = set(), []
        for i, p in enumerate(props):
            where = f"schema[0].properties[{i}]"
            cname = p.get("name")
            if not need(isinstance(cname, str) and SNAKE.match(cname or ""), f"{where}.name must be lower snake case"):
                continue
            where = f"column {cname}"
            need(cname not in seen, f"{where}: duplicate name")
            need(not cname.startswith("_"), f"{where}: leading underscore is reserved for loader columns")
            seen.add(cname)
            need(p.get("logicalType") in LOGICAL_TYPES, f"{where}: logicalType must be one of {', '.join(LOGICAL_TYPES)}")
            src = custom_properties(p).get("sourceColumn")
            need(src is None or (isinstance(src, str) and src.strip()), f"{where}: customProperties.sourceColumn must be a non-empty string")
            need(PHYSICAL_TYPE.match(str(p.get("physicalType", ""))), f"{where}: physicalType must be a Spark SQL type")
            for b in ("required", "primaryKey", "unique"):
                need(isinstance(p.get(b), bool), f"{where}: {b} must be true or false")
            need(p.get("classification") in CLASSIFICATIONS, f"{where}: classification must be one of {', '.join(CLASSIFICATIONS)}")
            need(p.get("description"), f"{where}: description is required")
            need(isinstance(p.get("examples"), list) and p.get("examples"), f"{where}: examples must be a non-empty list")
            if p.get("primaryKey") is True:
                pos = p.get("primaryKeyPosition")
                need(isinstance(pos, int) and pos >= 1, f"{where}: primaryKeyPosition (1, 2, ...) is required on a key column")
                need(p.get("required") is True, f"{where}: a primary key column must be required")
                pk_positions.append(pos)
        if pk_positions:
            need(sorted(pk_positions) == list(range(1, len(pk_positions) + 1)), "primaryKeyPosition values must be 1..n")
        quality = (obj.get("quality") or []) + (doc.get("quality") or [])
        need(quality, "quality rules are required (row count > 0, not null on required columns, primary key unique)")
    else:
        pk_positions = []

    servers = doc.get("servers") or []
    if need(servers, "servers must list one entry per environment"):
        for s in servers:
            env = s.get("environment")
            need(s.get("type") == "databricks", f"server {s.get('server')}: type must be databricks")
            need(env in ("dev", "stg", "prod"), f"server {s.get('server')}: environment must be dev, stg or prod")
            need(s.get("catalog") == f"{env}_{domain}", f"server {s.get('server')}: catalog must be <env>_<domain>")
            need(s.get("schema") == "standard", f"server {s.get('server')}: schema must be standard")

    roles_in_team = {m.get("role") for m in team_members(doc)}
    need({"owner", "steward"} <= roles_in_team, "team must include an owner and a steward")
    for r in doc.get("roles") or []:
        role = str(r.get("role", ""))
        need(
            re.match(rf"^acl_(dev|stg|prod)_{re.escape(str(domain))}_({'|'.join(ROLE_SUFFIXES)})$", role),
            f"role {role!r} must be acl_<env>_{domain}_<reader|writer|owner>",
        )
    need(doc.get("roles"), "roles must map access to the acl_<env>_<domain>_<role> groups")
    need(doc.get("support"), "support is required")
    sla = {p.get("property") for p in doc.get("slaProperties") or [] if isinstance(p, dict)}
    need({"frequency", "latency"} <= sla, "slaProperties must include frequency and latency")

    cp = custom_properties(doc)
    lt, ff, se = cp.get("loadType"), cp.get("fileFormat"), cp.get("schemaEvolution", "fail")
    need(lt in LOAD_TYPES, f"customProperties.loadType must be one of {', '.join(LOAD_TYPES)}")
    need(ff in FILE_FORMATS, f"customProperties.fileFormat must be one of {', '.join(FILE_FORMATS)}")
    need(se in SCHEMA_EVOLUTION, f"customProperties.schemaEvolution must be one of {', '.join(SCHEMA_EVOLUTION)}")
    need(isinstance(cp.get("fileOptions", {}), dict), "customProperties.fileOptions must be a mapping")
    if lt == "merge":
        need(pk_positions, "loadType merge needs primaryKey columns")
    if name_ok:
        expected = conventional_landing_path(domain, source, name[len(source) + 1:])
        need(cp.get("landingPath") == expected, f"customProperties.landingPath must be {expected}")
    return errs


def to_spec(doc: dict, env: str) -> DatasetSpec:
    errs = validate(doc)
    if errs:
        raise ValueError(f"contract {doc.get('name')!r} is invalid: " + "; ".join(errs))
    obj = doc["schema"][0]
    cp = custom_properties(doc)
    source = doc["dataProduct"]
    columns = tuple(
        Column(
            name=p["name"],
            source_name=custom_properties(p).get("sourceColumn") or p["name"],
            physical_type=p["physicalType"],
            required=p["required"],
            primary_key_position=p.get("primaryKeyPosition") if p["primaryKey"] else None,
            classification=p["classification"],
            description=str(p["description"]).strip(),
        )
        for p in obj["properties"]
    )
    return DatasetSpec(
        contract_id=str(doc["id"]),
        name=doc["name"],
        version=str(doc["version"]),
        domain=doc["domain"],
        source=source,
        dataset=doc["name"][len(source) + 1:],
        env=env,
        description=str(doc["description"]["purpose"]).strip(),
        columns=columns,
        load_type=cp["loadType"],
        file_format=cp["fileFormat"],
        file_options={str(k): str(v) for k, v in (cp.get("fileOptions") or {}).items()},
        schema_evolution=cp.get("schemaEvolution", "fail"),
    )


def contract_files(datasets_dir: str | Path) -> list[Path]:
    """Every datasets/<domain>/<table>/contract.odcs.yaml, sorted."""
    return sorted(Path(datasets_dir).glob(f"*/*/{CONTRACT_FILE}"))


def layout_errors(contract_path: str | Path, doc: dict) -> list[str]:
    """The folder must be datasets/<domain>/<table>/ for the contract's own domain and name."""
    path = Path(contract_path)
    table_dir, domain_dir = path.parent.name, path.parent.parent.name
    errs = []
    if path.name != CONTRACT_FILE:
        errs.append(f"the contract file must be named {CONTRACT_FILE}")
    if doc.get("domain") and domain_dir != doc["domain"]:
        errs.append(f"folder {domain_dir!r} is not the contract's domain {doc['domain']!r}")
    if doc.get("name") and table_dir != doc["name"]:
        errs.append(f"folder {table_dir!r} is not the contract's name (the table) {doc['name']!r}")
    return errs


def discover(datasets_dir: str | Path, env: str) -> list[DatasetSpec]:
    """Specs for every active or draft contract under datasets_dir, sorted by domain and table."""
    specs = []
    for path in contract_files(datasets_dir):
        doc = load(path)
        if doc.get("status") in ("deprecated", "retired"):
            continue
        specs.append(to_spec(doc, env))
    return specs


@dataclass(frozen=True)
class ColumnPlan:
    """How a file's columns line up with the contract."""
    missing_required: tuple[str, ...]
    missing_optional: tuple[str, ...]
    extra: tuple[str, ...]
    reject_reason: str | None


def plan_columns(spec: DatasetSpec, file_columns: list[str]) -> ColumnPlan:
    """Match by each column's source name (the file header)."""
    present = set(file_columns)
    missing_required = tuple(c.source_name for c in spec.columns if c.required and c.source_name not in present)
    missing_optional = tuple(c.source_name for c in spec.columns if not c.required and c.source_name not in present)
    known = set(spec.source_names)
    extra = tuple(c for c in file_columns if c not in known)
    reason = None
    if missing_required:
        reason = f"missing required columns: {', '.join(missing_required)}"
    elif extra and spec.schema_evolution == "fail":
        reason = f"columns not in the contract: {', '.join(extra)} (schemaEvolution: fail)"
    return ColumnPlan(missing_required, missing_optional, extra, reason)


def sql_quote(text: str) -> str:
    return "'" + text.replace("\\", "\\\\").replace("'", "\\'") + "'"


def create_table_sql(spec: DatasetSpec) -> str:
    cols = [
        f"`{c.name}` {c.physical_type}{' NOT NULL' if c.required else ''} COMMENT {sql_quote(c.description)}"
        for c in spec.columns
    ]
    if spec.schema_evolution == "rescue":
        cols.append(f"`{RESCUE_COLUMN}` STRING COMMENT 'Columns in the file but not in the contract, as JSON'")
    cols += [
        "`_source_file` STRING COMMENT 'Landing file this row came from'",
        "`_loaded_at` TIMESTAMP COMMENT 'When the loader wrote this row'",
    ]
    return (
        f"CREATE TABLE IF NOT EXISTS {spec.table} (\n  " + ",\n  ".join(cols) + "\n)"
        f"\nCOMMENT {sql_quote(spec.description)}"
        f"\nTBLPROPERTIES ('contract.id' = {sql_quote(spec.contract_id)}, 'contract.version' = {sql_quote(spec.version)})"
    )
