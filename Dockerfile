# The base image is pinned by digest: update the tag and the digest together (Dependabot does both).
FROM python:3.13.18-slim@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7

COPY requirements.txt /requirements.txt

# apt-get upgrade applies the Debian security fixes published since the base image was built.
# requirements.txt is compiled from requirements.in with every package pinned and hashed
# (pip-compile --generate-hashes), so --require-hashes installs exactly what was reviewed. That
# includes pip itself: the base image's pip bundles vulnerable copies of msgpack and urllib3.
# hadolint ignore=DL3008
RUN set -ex \
    && apt-get update \
    && apt-get -q upgrade -y \
    && apt-get -q install --no-install-recommends -y -V git \
    && rm -rf /var/lib/apt/lists/* \
    && python3 -m pip install --no-cache-dir --require-hashes --no-deps -r /requirements.txt \
    && python3 -m pip check \
    && rm /requirements.txt

COPY files/entrypoint.sh /entrypoint.sh

# No USER: GitHub runs Docker actions as root and documents that they must not set one, since
# the action reads and writes the runner's workspace as root (see .trivyignore.yaml).
ENTRYPOINT ["/entrypoint.sh"]

LABEL "org.opencontainers.image.documentation"="https://docs.osism.tech" \
      "org.opencontainers.image.licenses"="ASL 2.0" \
      "org.opencontainers.image.source"="https://github.com/osism/ansible-lint-action" \
      "org.opencontainers.image.url"="https://www.osism.tech" \
      "org.opencontainers.image.vendor"="OSISM GmbH" \
      "maintainer"="OSISM GmbH <info@osism.tech>" \
      "repository"="https://github.com/osism/ansible-lint-action" \
      "homepage"="https://github.com/osism/ansible-lint-action" \
      "com.github.actions.name"="ansible-lint" \
      "com.github.actions.description"="Run Ansible Lint" \
      "com.github.actions.icon"="activity" \
      "com.github.actions.color"="gray-dark"
