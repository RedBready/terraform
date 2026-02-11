#!/usr/bin/env bash
# build.sh — Build an AWS Ubuntu EC2 instance in ssh or tcp mode
# Usage: ./build.sh <mode> [-p port] <instance-name> [ip1] [ip2] [ip3] ...
#
# Modes:
#   ssh  — Password-auth SSH user on a configurable port (default 22)
#   tcp  — Key-only instance; opens an arbitrary TCP port (-p required)
#
# Examples:
#   ./build.sh ssh acmeMule
#   ./build.sh ssh -p 2222 acmeMule 100.1.1.2
#   ./build.sh tcp -p 8080 testTCP 10.0.0.0/24 192.168.1.0/24
#
# Each instance gets its own Terraform workspace so multiple instances
# can coexist and be destroyed independently.

set -euo pipefail

# ─── Usage ──────────────────────────────────────────────────────────────────

usage() {
  echo "Usage: $0 <mode> [-p port] [-h] <instance-name> [additional-ip-or-cidr] ..."
  echo ""
  echo "Modes:"
  echo "  ssh    Password-auth SSH user on a configurable port (default 22)"
  echo "  tcp    Key-only instance; -p <port> is required"
  echo ""
  echo "Options:"
  echo "  -p port          SSH port (ssh mode, default 22) or TCP port (tcp mode, required)"
  echo "  -h               Show this help message"
  echo ""
  echo "Arguments:"
  echo "  instance-name    Name tag for the EC2 instance"
  echo "  additional-ips   Optional IP addresses or CIDR ranges to allow access from"
  echo ""
  echo "Examples:"
  echo "  $0 ssh acmeMule"
  echo "  $0 ssh -p 2222 acmeMule 100.1.1.2"
  echo "  $0 tcp -p 8080 testTCP 10.0.0.0/24 192.168.1.0/24"
}

# ─── Parse mode (first positional arg) ─────────────────────────────────────

if [[ $# -lt 1 ]]; then
  usage
  exit 1
fi

MODE="$1"
shift

if [[ "$MODE" == "-h" || "$MODE" == "--help" ]]; then
  usage
  exit 0
fi

if [[ "$MODE" != "ssh" && "$MODE" != "tcp" ]]; then
  echo "Error: first argument must be a mode: 'ssh' or 'tcp'" >&2
  echo ""
  usage
  exit 1
fi

# ─── Parse options ──────────────────────────────────────────────────────────

PORT=""

while getopts ":p:h" opt; do
  case $opt in
    p) PORT="$OPTARG" ;;
    h) usage; exit 0 ;;
    \?) echo "Unknown option: -$OPTARG" >&2; exit 1 ;;
    :) echo "Option -$OPTARG requires an argument (port number)" >&2; exit 1 ;;
  esac
done
shift $((OPTIND - 1))

# ─── Validate arguments ─────────────────────────────────────────────────────

if [ $# -lt 1 ]; then
  usage
  exit 1
fi

# TCP mode requires -p
if [[ "$MODE" == "tcp" && -z "$PORT" ]]; then
  echo "Error: tcp mode requires -p <port>" >&2
  exit 1
fi

INSTANCE_NAME="$1"
shift

# Collect additional IPs, append /32 to bare IPs
ADDITIONAL_IPS=()
for ip in "$@"; do
  if [[ ! "$ip" =~ / ]]; then
    ip="${ip}/32"
  fi
  ADDITIONAL_IPS+=("$ip")
done

# ─── Generate password (ssh mode only) ──────────────────────────────────────

if [[ "$MODE" == "ssh" ]]; then
  # Use the system dictionary, pick 4 random lowercase words (5-8 chars each)
  WORDLIST="/usr/share/dict/words"
  if [[ ! -f "$WORDLIST" ]]; then
    echo "[!] System word list not found at ${WORDLIST}, falling back to random string."
    SSH_PASSWORD=$(openssl rand -base64 18 | tr -d '/+=' | head -c 20)
  else
    SSH_PASSWORD=$(set +o pipefail; grep -E '^[a-z]{5,8}$' "$WORDLIST" | awk 'BEGIN{srand()} {print rand() "\t" $0}' | sort -n | head -n 4 | cut -f2 | paste -sd '-' -)
  fi
else
  SSH_PASSWORD=""
fi

# ─── Terraform init & workspace ─────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

INSTANCE_TRACKER="${SCRIPT_DIR}/.instances"

if [ ! -d ".terraform" ]; then
  echo "==> Initializing Terraform..."
  terraform init
fi

# Create or switch to a workspace named after the instance
if [[ -d "terraform.tfstate.d/${INSTANCE_NAME}" ]]; then
  echo "==> Switching to existing workspace '${INSTANCE_NAME}'..."
  terraform workspace select "$INSTANCE_NAME"
else
  echo "==> Creating new workspace '${INSTANCE_NAME}'..."
  terraform workspace new "$INSTANCE_NAME"
fi

# ─── Build the var arguments ────────────────────────────────────────────────

TF_VARS=(
  -var "instance_name=${INSTANCE_NAME}"
  -var "ssh_password=${SSH_PASSWORD}"
  -var "mode=${MODE}"
)

# Port: ssh_port in ssh mode, tcp_port in tcp mode
if [[ -n "$PORT" ]]; then
  if [[ "$MODE" == "ssh" ]]; then
    TF_VARS+=(-var "ssh_port=${PORT}")
  else
    TF_VARS+=(-var "tcp_port=${PORT}")
  fi
fi

# Build the additional_ips list for Terraform
if [[ ${#ADDITIONAL_IPS[@]} -gt 0 ]]; then
  IP_LIST=$(printf ',"%s"' "${ADDITIONAL_IPS[@]}")
  IP_LIST="[${IP_LIST:1}]" # Remove leading comma
  TF_VARS+=(-var "additional_ips=${IP_LIST}")
fi

# ─── Apply ──────────────────────────────────────────────────────────────────

echo "==> Building EC2 instance '${INSTANCE_NAME}' (mode: ${MODE})..."
terraform apply -auto-approve "${TF_VARS[@]}"

# ─── Track the instance ────────────────────────────────────────────────────

# Remove any previous entry for this name, then add the current one
touch "$INSTANCE_TRACKER"
grep -v "^${INSTANCE_NAME}|" "$INSTANCE_TRACKER" > "${INSTANCE_TRACKER}.tmp" 2>/dev/null || true
mv "${INSTANCE_TRACKER}.tmp" "$INSTANCE_TRACKER"

PUBLIC_IP=$(terraform output -raw public_ip)
INSTANCE_ID=$(terraform output -raw instance_id)
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')

echo "${INSTANCE_NAME}|${PUBLIC_IP}|${INSTANCE_ID}|${TIMESTAMP}" >> "$INSTANCE_TRACKER"

# ─── Output ─────────────────────────────────────────────────────────────────

echo ""
echo "============================================"
echo "  EC2 Instance Ready"
echo "============================================"
echo "  Instance Name : ${INSTANCE_NAME}"
echo "  Public IP     : ${PUBLIC_IP}"
echo "  Instance ID   : ${INSTANCE_ID}"
echo "  Mode          : ${MODE}"

if [[ "$MODE" == "ssh" ]]; then
  DISPLAY_PORT="${PORT:-22}"
  if [[ "$DISPLAY_PORT" == "22" ]]; then
    SSH_CMD="ssh ssh@${PUBLIC_IP}"
  else
    SSH_CMD="ssh -p ${DISPLAY_PORT} ssh@${PUBLIC_IP}"
  fi

  echo "  SSH Port      : ${DISPLAY_PORT}"
  echo "  SSH Username  : ssh"
  echo "  SSH Password  : ${SSH_PASSWORD}"
  echo ""
  echo "  Connect with  : ${SSH_CMD}"
else
  KEY_PAIR_NAME="${KEY_PAIR_NAME:-}"
  echo "  TCP Port      : ${PORT}"
  echo "  Key Pair      : ${KEY_PAIR_NAME}"
  echo ""
  echo "  Admin SSH     : ssh ubuntu@${PUBLIC_IP}"
fi

echo "============================================"
echo ""
echo "NOTE: The instance may take 1-2 minutes for"
echo "      user_data provisioning to complete."
echo "      Wait before attempting to connect."
