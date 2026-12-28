"""One reader per file format: how a landed file becomes a DataFrame of raw values.

The contract's customProperties.fileFormat picks the reader; fileOptions are passed through as
Spark reader options. Readers never apply the contract schema: values arrive as the file has
them (CSV and JSON as strings) so loader.conform() can try_cast each column and loader.check()
can name the column whose values do not fit. To support a new format, add a reader here and
its name to contract.FILE_FORMATS.
"""
from __future__ import annotations

from typing import Callable

from pyspark.sql import DataFrame, SparkSession

from standard_ingest.contract import FILE_FORMATS, DatasetSpec


def read_csv(spark: SparkSession, path: str, options: dict) -> DataFrame:
    opts = {"header": "true", **options, "inferSchema": "false"}
    return spark.read.options(**opts).csv(path)


def read_json(spark: SparkSession, path: str, options: dict) -> DataFrame:
    opts = {"primitivesAsString": "true", **options}
    return spark.read.options(**opts).json(path)


def read_parquet(spark: SparkSession, path: str, options: dict) -> DataFrame:
    return spark.read.options(**options).parquet(path)


READERS: dict[str, Callable[[SparkSession, str, dict], DataFrame]] = {
    "csv": read_csv,
    "json": read_json,
    "parquet": read_parquet,
}
assert set(READERS) == set(FILE_FORMATS), "every contract fileFormat needs a reader"


def read(spark: SparkSession, spec: DatasetSpec, path: str) -> DataFrame:
    return READERS[spec.file_format](spark, path, dict(spec.file_options))
