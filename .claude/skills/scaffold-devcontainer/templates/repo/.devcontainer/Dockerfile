# Local dev container for the infra repo: Linux (Ubuntu 24.04, the GitHub runner OS), native on
# arm64 and amd64. Terraform and the Databricks CLI at the versions CI pins (tool-versions), the
# AWS CLI for logins, and Checkov from a hashed lock at the version the security scan runs.
# Built locally; never published. Build context is the repo root (devcontainer.json).
FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

COPY tool-versions .devcontainer/install-tools.sh .devcontainer/aws-cli.asc /tmp/tools/
RUN bash /tmp/tools/install-tools.sh python terraform databricks aws socat

# Checkov, exactly the hashed lock, in a venv (the distribution's Python is externally managed).
COPY requirements-dev.txt /tmp/tools/
RUN python3 -m venv /opt/venv \
 && /opt/venv/bin/pip install --no-cache-dir --require-hashes -r /tmp/tools/requirements-dev.txt \
 && chown -R vscode:vscode /opt/venv \
 && rm -rf /tmp/tools

# Terraform's working data and provider cache live in the dbx-dev-terraform volume, not in the
# repo's infrastructure/.terraform, so the container never touches the host's own init.
ENV PATH=/opt/venv/bin:$PATH \
    VIRTUAL_ENV=/opt/venv \
    DEV_CONTAINER=1 \
    CHECKPOINT_DISABLE=1 \
    TF_DATA_DIR=/home/vscode/.terraform.d/data \
    TF_PLUGIN_CACHE_DIR=/home/vscode/.terraform.d/plugin-cache \
    DATABRICKS_CONFIG_FILE=/home/vscode/.databricks/databrickscfg

# Volumes mounted here take these owners when first created, so they survive rebuilds.
RUN install -d -o vscode -g vscode /home/vscode/.databricks /home/vscode/.aws \
      /home/vscode/.terraform.d /home/vscode/.terraform.d/plugin-cache
