#!/usr/bin/env bash
# destroy.sh — Destroy one or more AWS Ubuntu EC2 instances by name
# Usage: ./destroy.sh <name1> [name2] [name3] ...
#        ./destroy.sh --all
#        ./destroy.sh -l | -list | --list

set -euo pipefail

# ─── Navigate to script directory ───────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

INSTANCE_TRACKER="${SCRIPT_DIR}/.instances"

# ─── Usage ──────────────────────────────────────────────────────────────────

usage() {
  echo "Usage: $0 [-h] <instance-name> [instance-name] ..."
  echo "       $0 --all"
  echo "       $0 -l | -list | --list"
  echo ""
  echo "Options:"
  echo "  -l, -list, --list   List all tracked instances"
  echo "  --all               Destroy ALL active instances"
  echo "  -h                  Show this help message"
  echo ""
  echo "Examples:"
  echo "  $0 acmeMule"
  echo "  $0 acmeMule betaMule gammaMule"
  echo "  $0 --all"
}

# ─── List option ────────────────────────────────────────────────────────────

if [[ "${1:-}" == "-l" || "${1:-}" == "-list" || "${1:-}" == "--list" ]]; then
  # Get workspaces (exclude "default")
  WORKSPACES=$(terraform workspace list 2>/dev/null | grep -v '^\*\? *default$' | sed 's/^[ *]*//' | sed '/^$/d')

  if [[ -z "$WORKSPACES" ]]; then
    echo "No active instances."
    exit 0
  fi

  echo ""
  echo "============================================"
  echo "  Active EC2 Instances (Workspaces)"
  echo "============================================"
  printf "  %-20s %-16s %-22s %s\n" "NAME" "PUBLIC IP" "INSTANCE ID" "CREATED"
  echo "  --------------------------------------------------------------------"

  while IFS= read -r ws; do
    # Try to get supplementary info from tracker
    ip="-"
    id="-"
    ts="-"
    if [[ -f "$INSTANCE_TRACKER" ]]; then
      tracker_line=$(grep "^${ws}|" "$INSTANCE_TRACKER" 2>/dev/null || true)
      if [[ -n "$tracker_line" ]]; then
        ip=$(echo "$tracker_line" | cut -d'|' -f2)
        id=$(echo "$tracker_line" | cut -d'|' -f3)
        ts=$(echo "$tracker_line" | cut -d'|' -f4)
      fi
    fi
    printf "  %-20s %-16s %-22s %s\n" "$ws" "$ip" "$id" "$ts"
  done <<< "$WORKSPACES"

  echo "============================================"
  echo ""
  exit 0
fi

# ─── Help ───────────────────────────────────────────────────────────────────

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

# ─── Validate arguments ─────────────────────────────────────────────────────

if [ $# -lt 1 ]; then
  usage
  exit 1
fi

# ─── Resolve --all to the full list of workspaces ───────────────────────────

if [[ "$1" == "--all" ]]; then
  ALL_WORKSPACES=$(terraform workspace list 2>/dev/null | grep -v '^\*\? *default$' | sed 's/^[ *]*//' | sed '/^$/d')

  if [[ -z "$ALL_WORKSPACES" ]]; then
    echo "No active instances to destroy."
    exit 0
  fi

  # Convert newline-separated list into positional params
  INSTANCES=()
  while IFS= read -r ws; do
    INSTANCES+=("$ws")
  done <<< "$ALL_WORKSPACES"

  echo "This will destroy ALL ${#INSTANCES[@]} instance(s):"
  for name in "${INSTANCES[@]}"; do
    echo "  - ${name}"
  done
  echo ""
  read -r -p "Are you sure? [y/N] " confirm
  if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
    echo "Aborted."
    exit 0
  fi
else
  INSTANCES=("$@")
fi

# ─── Destroy function ──────────────────────────────────────────────────────

destroy_instance() {
  local name="$1"

  if [[ ! -d "terraform.tfstate.d/${name}" ]]; then
    echo "[!] No workspace found for '${name}'. Skipping."

    # Still remove from tracker if present
    if [[ -f "$INSTANCE_TRACKER" ]]; then
      grep -v "^${name}|" "$INSTANCE_TRACKER" > "${INSTANCE_TRACKER}.tmp" 2>/dev/null || true
      mv "${INSTANCE_TRACKER}.tmp" "$INSTANCE_TRACKER"
    fi
    return 1
  fi

  terraform workspace select "$name"

  echo "==> Destroying EC2 instance '${name}'..."
  if terraform destroy -auto-approve \
    -var "instance_name=${name}"; then
    echo "    Destroyed: ${name}"
  else
    echo "[!] Destroy failed for '${name}' — may already be gone."
  fi

  # Clean up workspace and tracker
  terraform workspace select default
  terraform workspace delete "$name" 2>/dev/null || true

  if [[ -f "$INSTANCE_TRACKER" ]]; then
    grep -v "^${name}|" "$INSTANCE_TRACKER" > "${INSTANCE_TRACKER}.tmp" 2>/dev/null || true
    mv "${INSTANCE_TRACKER}.tmp" "$INSTANCE_TRACKER"
  fi
}

# ─── Run destroys ──────────────────────────────────────────────────────────

FAILED=()
SUCCEEDED=()

for INSTANCE_NAME in "${INSTANCES[@]}"; do
  echo ""
  if destroy_instance "$INSTANCE_NAME"; then
    SUCCEEDED+=("$INSTANCE_NAME")
  else
    FAILED+=("$INSTANCE_NAME")
  fi
done

# ─── Summary ────────────────────────────────────────────────────────────────

echo ""
echo "============================================"
if [[ ${#INSTANCES[@]} -eq 1 ]]; then
  if [[ ${#SUCCEEDED[@]} -eq 1 ]]; then
    echo "  Infrastructure destroyed for: ${SUCCEEDED[0]}"
  else
    echo "  Failed to destroy: ${FAILED[0]}"
  fi
else
  echo "  Destroy Summary"
  echo "============================================"
  if [[ ${#SUCCEEDED[@]} -gt 0 ]]; then
    echo "  Destroyed (${#SUCCEEDED[@]}):"
    for name in "${SUCCEEDED[@]}"; do
      echo "    - ${name}"
    done
  fi
  if [[ ${#FAILED[@]} -gt 0 ]]; then
    echo "  Failed (${#FAILED[@]}):"
    for name in "${FAILED[@]}"; do
      echo "    - ${name}"
    done
  fi
fi
echo "============================================"
echo ""
