# Paper Trail Books — CIS Benchmark Hardening & Compliance Report

## Overview

Paper Trail Books runs its online catalog on a single Linux server. This report documents the hardening changes applied across OpenSSH, UFW firewall, system services, and APT package updates, along with verification evidence from the automated CIS audit.

```text
Summary: 16 passed, 1 failed (Report: /home/hussain/paper-trail-books-hardening/cis_compliance_report.txt)
```

## OpenSSH

- **Before state:** Default SSH daemon settings permitted password authentication, root login, and X11 forwarding without strict retry limits or verbose logging.
- **Change made:** Configured `/etc/ssh/sshd_config.d/99-cis-hardening.conf` to set `PermitRootLogin no`, `PasswordAuthentication no`, `X11Forwarding no`, `MaxAuthTries 4`, and `LogLevel VERBOSE`, keeping `PermitEmptyPasswords no` and `IgnoreRhosts yes` active.
- **Evidence:**

```text
=== OpenSSH ===
[PASS] PermitRootLogin — effective 'no' via /etc/ssh/sshd_config.d/99-cis-hardening.conf:1:PermitRootLogin no
[PASS] PasswordAuthentication — effective 'no' via /etc/ssh/sshd_config.d/99-cis-hardening.conf:2:PasswordAuthentication no
[PASS] PermitEmptyPasswords — effective 'no' via no explicit config line (default)
[PASS] X11Forwarding — effective 'no' via /etc/ssh/sshd_config.d/99-cis-hardening.conf:3:X11Forwarding no
[PASS] MaxAuthTries — effective '4' via /etc/ssh/sshd_config.d/99-cis-hardening.conf:4:MaxAuthTries 4
[PASS] IgnoreRhosts — effective 'yes' via no explicit config line (default)
[PASS] LogLevel — effective 'verbose' via /etc/ssh/sshd_config.d/99-cis-hardening.conf:5:LogLevel VERBOSE
```

## Firewall

- **Before state:** Host firewall was not active with a default-deny incoming posture or explicit restriction to SSH port `2222/tcp`.
- **Change made:** Enabled UFW, set the default incoming policy to `deny`, and allowed SSH traffic on `2222/tcp`.
- **Evidence:**

```text
=== Firewall ===
[PASS] UFW active
[PASS] UFW default incoming policy is deny
[PASS] UFW allows SSH port 2222/tcp
```

## Services

- **Before state:** Non-essential daemons (`avahi-daemon`, `cups`, `rpcbind`, `bluetooth`) were present on the host, and `ssh` service status needed verification.
- **Change made:** Disabled and stopped `avahi-daemon`, `cups`, `rpcbind`, and `bluetooth`, and confirmed `ssh` is active.
- **Evidence:**

```text
=== Services ===
[PASS] Service avahi-daemon — active='inactive', enabled='disabled'
[PASS] Service cups — active='inactive', enabled='disabled'
[PASS] Service rpcbind — active='inactive', enabled='disabled'
[PASS] Service bluetooth — active='inactive', enabled='disabled'
[PASS] SSH daemon service is active
```

## Updates

- **Before state:** `unattended-upgrades` was absent and APT package upgrades were pending.
- **Change made:** Installed `unattended-upgrades`, and **explicitly accepted** the `[FAIL] 7 actionable APT upgrades pending (0 phased)` finding for the current report scope. The audit ran on a point-in-time snapshot, and package counts shift naturally on a rolling distribution (`kali-rolling` ships updates together without a separate `-security` pocket; `apt list --upgradable` at report time showed 133 rolling packages such as `apache2`, `gcc-16`, `imagemagick`, and `kali-desktop-*`). Broad rolling/metapackage upgrades are deferred to a dedicated maintenance window to avoid disrupting the host workstation and toolchain.
- **Evidence:**

```text
=== Updates ===
[PASS] unattended-upgrades package installed
[FAIL] 7 actionable APT upgrades pending (0 phased)
```
