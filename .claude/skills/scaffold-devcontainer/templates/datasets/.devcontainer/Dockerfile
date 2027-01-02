# Local dev container for the standard-datasets repo: Linux (Ubuntu 24.04, the GitHub runner OS),
# native on arm64 and amd64. The same Python, Java, Databricks CLI and Python packages as CI,
# pinned by tool-versions and requirements-dev.txt. Built locally; never published.
# Build context is the repo root (devcontainer.json), so the pin files are read from where CI
# reads them.
FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

COPY tool-versions .devcontainer/install-tools.sh /tmp/tools/
RUN bash /tmp/tools/install-tools.sh python java databricks socat

# Exactly the hashed lock CI installs, in a venv (the distribution's Python is externally
# managed). The repo itself is installed editable when the container is created (make install).
COPY requirements-dev.txt /tmp/tools/
RUN python3 -m venv /opt/venv \
 && /opt/venv/bin/pip install --no-cache-dir --require-hashes -r /tmp/tools/requirements-dev.txt \
 && chown -R vscode:vscode /opt/venv \
 && rm -rf /tmp/tools

ENV PATH=/opt/venv/bin:$PATH \
    VIRTUAL_ENV=/opt/venv \
    DEV_CONTAINER=1 \
    JAVA_HOME=/usr/lib/jvm/pinned-java \
    REQUIRE_SPARK=1 \
    SPARK_LOCAL_IP=127.0.0.1 \
    DATABRICKS_CONFIG_FILE=/home/vscode/.databricks/databrickscfg

# The login volume mounted here takes this owner when first created, so it survives rebuilds.
RUN install -d -o vscode -g vscode /home/vscode/.databricks
