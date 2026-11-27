#!/usr/bin/env bash
set -u
export PATH="/usr/sbin:/sbin:/usr/bin:/bin:${PATH:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORT_FILE="${SCRIPT_DIR}/cis_compliance_report.txt"
PASS_COUNT=0
FAIL_COUNT=0
: > "$REPORT_FILE"

log_line() {
  printf '%s\n' "$1" | tee -a "$REPORT_FILE"
}

record_result() {
  local status="$1" msg="$2"
  if [ "$status" = "PASS" ]; then
    PASS_COUNT=$((PASS_COUNT + 1))
    log_line "[PASS] $msg"
  else
    FAIL_COUNT=$((FAIL_COUNT + 1))
    log_line "[FAIL] $msg"
  fi
}

if [ "$(id -u)" -eq 0 ]; then
  SSHD_DUMP=$(sshd -T 2>/dev/null || true)
else
  SSHD_DUMP=$(sudo -n sshd -T 2>/dev/null || true)
fi

find_sshd_source_line() {
  local param="$1" cfg="/etc/ssh/sshd_config" inc_line match
  [ -f "$cfg" ] || return 1
  inc_line=$(awk 'tolower($1)=="include" {print NR; exit}' "$cfg")
  if [ -n "$inc_line" ]; then
    match=$(awk -v lim="$inc_line" -v p="$param" 'NR < lim && tolower($1)==tolower(p) {print FILENAME":"NR":"$0; exit}' "$cfg")
    [ -n "$match" ] && { printf '%s\n' "$match"; return 0; }
    for f in /etc/ssh/sshd_config.d/*.conf; do
      [ -f "$f" ] || continue
      match=$(awk -v p="$param" 'tolower($1)==tolower(p) {print FILENAME":"NR":"$0; exit}' "$f")
      [ -n "$match" ] && { printf '%s\n' "$match"; return 0; }
    done
    match=$(awk -v start="$inc_line" -v p="$param" 'NR > start && tolower($1)==tolower(p) {print FILENAME":"NR":"$0; exit}' "$cfg")
    [ -n "$match" ] && { printf '%s\n' "$match"; return 0; }
  else
    match=$(awk -v p="$param" 'tolower($1)==tolower(p) {print FILENAME":"NR":"$0; exit}' "$cfg")
    [ -n "$match" ] && { printf '%s\n' "$match"; return 0; }
  fi
  return 1
}

check_ssh_param() {
  local param="$1" expected="$2" key val src
  key=$(printf '%s' "$param" | tr '[:upper:]' '[:lower:]')
  val=$(printf '%s\n' "$SSHD_DUMP" | awk -v k="$key" 'tolower($1)==k {print tolower($2); exit}')
  src=$(find_sshd_source_line "$param" || true)
  [ -z "$src" ] && src="no explicit config line (default)"

  if [ -z "$val" ]; then
    record_result "FAIL" "$param — sshd -T returned empty ($src; expected '$expected')"
    return
  fi
  if [ "$val" = "$expected" ]; then
    record_result "PASS" "$param — effective '$val' via $src"
  else
    record_result "FAIL" "$param — effective '$val' (expected '$expected') via $src"
  fi
}

check_service_disabled() {
  local svc="$1" active enabled
  if ! command -v systemctl >/dev/null 2>&1; then
    record_result "FAIL" "Service $svc — systemctl unavailable"
    return
  fi
  active=$(systemctl is-active "$svc" 2>/dev/null || true)
  enabled=$(systemctl is-enabled "$svc" 2>/dev/null || true)
  if [ "$active" != "active" ] && { [ "$enabled" = "disabled" ] || [ "$enabled" = "masked" ] || [ "$enabled" = "static" ] || [ "$enabled" = "indirect" ]; }; then
    record_result "PASS" "Service $svc — active='$active', enabled='$enabled'"
  else
    record_result "FAIL" "Service $svc — active='$active', enabled='$enabled' (expected inactive and disabled/masked)"
  fi
}

log_line "=== OpenSSH ==="
check_ssh_param "PermitRootLogin" "no"
check_ssh_param "PasswordAuthentication" "no"
check_ssh_param "PermitEmptyPasswords" "no"
check_ssh_param "X11Forwarding" "no"
check_ssh_param "MaxAuthTries" "4"
check_ssh_param "IgnoreRhosts" "yes"
check_ssh_param "LogLevel" "verbose"

log_line ""
log_line "=== Firewall ==="
if command -v ufw >/dev/null 2>&1; then
  UFW_STATUS=$(ufw status verbose 2>/dev/null || true)
  if printf '%s\n' "$UFW_STATUS" | grep -q "^Status: active"; then
    record_result "PASS" "UFW active"
  else
    record_result "FAIL" "UFW not active"
  fi

  if printf '%s\n' "$UFW_STATUS" | grep -qi "Default:.*deny (incoming)"; then
    record_result "PASS" "UFW default incoming policy is deny"
  else
    record_result "FAIL" "UFW default incoming policy is not deny"
  fi

  if printf '%s\n' "$UFW_STATUS" | grep -qi "2222/tcp"; then
    record_result "PASS" "UFW allows SSH port 2222/tcp"
  else
    record_result "FAIL" "UFW missing explicit allow rule for 2222/tcp"
  fi
else
  record_result "FAIL" "ufw command not found"
fi

log_line ""
log_line "=== Services ==="
for svc in avahi-daemon cups rpcbind bluetooth; do
  if command -v systemctl >/dev/null 2>&1 && systemctl list-unit-files "${svc}.service" >/dev/null 2>&1 && systemctl list-unit-files "${svc}.service" | grep -q "${svc}.service"; then
    check_service_disabled "$svc"
  fi
done
if command -v systemctl >/dev/null 2>&1; then
  if systemctl is-active --quiet ssh 2>/dev/null || systemctl is-active --quiet sshd 2>/dev/null; then
    record_result "PASS" "SSH daemon service is active"
  else
    record_result "FAIL" "SSH daemon service is not active"
  fi
fi

log_line ""
log_line "=== Updates ==="
if command -v apt-get >/dev/null 2>&1; then
  if dpkg -l unattended-upgrades 2>/dev/null | grep -q "^ii"; then
    record_result "PASS" "unattended-upgrades package installed"
  else
    record_result "FAIL" "unattended-upgrades package not installed"
  fi

  UPG_PKGS=$(apt list --upgradable 2>/dev/null | awk -F'/' 'NR>1 && $1!="" {print $1}')
  if [ -z "$UPG_PKGS" ]; then
    record_result "PASS" "No pending APT package upgrades"
  else
    PHASED_COUNT=0
    REAL_COUNT=0
    for pkg in $UPG_PKGS; do
      if apt-cache policy "$pkg" 2>/dev/null | grep -q "phased"; then
        PHASED_COUNT=$((PHASED_COUNT + 1))
      else
        REAL_COUNT=$((REAL_COUNT + 1))
      fi
    done
    if [ "$REAL_COUNT" -eq 0 ]; then
      record_result "PASS" "No actionable APT upgrades ($PHASED_COUNT deferred by APT phasing)"
    else
      record_result "FAIL" "$REAL_COUNT actionable APT upgrades pending ($PHASED_COUNT phased)"
    fi
  fi
else
  record_result "FAIL" "apt-get not available"
fi

TOTAL_COUNT=$((PASS_COUNT + FAIL_COUNT))
TOP_SUMMARY="Compliance Score: ${PASS_COUNT}/${TOTAL_COUNT} passed (${FAIL_COUNT} failed)"
log_line ""
log_line "Summary: ${PASS_COUNT} passed, ${FAIL_COUNT} failed (Report: ${REPORT_FILE})"

if grep -q "^Kernel:" "$REPORT_FILE"; then
  awk -v sum="$TOP_SUMMARY" '
    { print }
    /^Kernel:/ && !done { print sum; done=1 }
  ' "$REPORT_FILE" > "${REPORT_FILE}.tmp" && mv "${REPORT_FILE}.tmp" "$REPORT_FILE"
fi
[ "$FAIL_COUNT" -eq 0 ]
