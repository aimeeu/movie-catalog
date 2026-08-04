#!/usr/bin/env bash
# Build the three movie-catalog Docker images locally and push them onto
# every Multipass Nomad client VM (docker save / multipass transfer /
# docker load) — see deploy/nomad/README.md "Getting images onto every
# Nomad client".
#
# Usage:
#   deploy/nomad/scripts/push-images.sh
#
# - Always rebuilds all three images (backend, frontend, database) fresh.
# - Discovers client VMs via `multipass list` — any instance whose name
#   contains "client" (matches this cluster's naming: *-client-N,
#   *-ingress-client-N; excludes *-server-N).
# - Always transfers and loads on every discovered, running client VM.
# - A failure on one VM doesn't stop the others; failures are summarized
#   at the end.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
TARBALL="/tmp/movie-catalog-images.tar"
REMOTE_TARBALL="/tmp/movie-catalog-images.tar"

echo "==> Building images"
docker build -t movie-catalog-backend:v1 "${REPO_ROOT}/backend"
docker build -t movie-catalog-frontend:v1 "${REPO_ROOT}/frontend"
docker build -t movie-catalog-database:v1 "${REPO_ROOT}/database"

echo "==> Saving images to ${TARBALL}"
docker save \
  movie-catalog-backend:v1 \
  movie-catalog-frontend:v1 \
  movie-catalog-database:v1 \
  -o "${TARBALL}"

echo "==> Discovering Nomad client VMs (multipass instances with \"client\" in the name)"
CLIENTS=()
STATES=()
while IFS=, read -r name state _rest; do
  CLIENTS+=("${name}")
  STATES+=("${state}")
done < <(multipass list --format csv | tail -n +2 | grep client || true)

if [ "${#CLIENTS[@]}" -eq 0 ]; then
  echo "No Multipass instances matching \"client\" found. Is the cluster running (multipass list)?" >&2
  rm -f "${TARBALL}"
  exit 1
fi

echo "Found ${#CLIENTS[@]} client VM(s): ${CLIENTS[*]}"

SUCCEEDED=()
SKIPPED=()
FAILED=()

for i in "${!CLIENTS[@]}"; do
  vm="${CLIENTS[$i]}"
  state="${STATES[$i]}"

  if [ "${state}" != "Running" ]; then
    echo "==> ${vm}: skipping (state: ${state}, not Running)"
    SKIPPED+=("${vm}")
    continue
  fi

  echo "==> ${vm}: transferring image tarball"
  if ! multipass transfer "${TARBALL}" "${vm}:${REMOTE_TARBALL}"; then
    echo "==> ${vm}: transfer failed" >&2
    FAILED+=("${vm}")
    continue
  fi

  echo "==> ${vm}: loading images"
  if ! multipass exec "${vm}" -- docker load -i "${REMOTE_TARBALL}"; then
    echo "==> ${vm}: docker load failed" >&2
    FAILED+=("${vm}")
    continue
  fi

  multipass exec "${vm}" -- rm -f "${REMOTE_TARBALL}"
  SUCCEEDED+=("${vm}")
done

rm -f "${TARBALL}"

echo ""
echo "==> Summary"
echo "  Succeeded: ${SUCCEEDED[*]:-none}"
echo "  Skipped (not running): ${SKIPPED[*]:-none}"
echo "  Failed: ${FAILED[*]:-none}"

if [ "${#FAILED[@]}" -gt 0 ]; then
  exit 1
fi
