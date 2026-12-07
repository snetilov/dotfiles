#!/usr/bin/env bash
# Clamp TCP MSS so WSL traffic survives a VPN whose path MTU is lower than the
# interface MTU and which drops ICMP "fragmentation needed" (PMTUD black hole).
# Safe to re-run: every run rewrites the managed files and reloads the rules.
set -euo pipefail

readonly SCRIPT_NAME=${0##*/}
readonly NFT_FAMILY=inet
readonly NFT_NAME=mss_clamp
readonly NFT_FILE=/etc/nftables-mss-clamp.nft
readonly SYSCTL_FILE=/etc/sysctl.d/90-vpn-mtu.conf
readonly UNIT_NAME=mss-clamp.service
readonly UNIT_FILE=/etc/systemd/system/$UNIT_NAME
readonly DEFAULT_MSS=1260

usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [install|status|uninstall] [--mss N]

  install    (default) write config, apply it now and on every WSL boot
  status     show sysctl values, loaded nft table and service state
  uninstall  remove the clamp and restore kernel defaults

  --mss N    MSS to clamp to (536-1460, default $DEFAULT_MSS).
             Use path MTU - 40 - safety margin; path MTU 1318 -> 1260.
EOF
}

log() { printf '%s: %s\n' "$SCRIPT_NAME" "$*"; }
die() { log "error: $*" >&2; exit 1; }

has_systemd() { [[ -d /run/systemd/system ]]; }

write_file() {
  local path=$1 content=$2 tmp
  if [[ -f $path && "$(<"$path")" == "$content" ]]; then
    log "unchanged $path"
    return
  fi
  tmp=$(mktemp "$path.XXXXXX")
  printf '%s\n' "$content" >"$tmp"
  chmod 0644 "$tmp"
  mv -f "$tmp" "$path"
  log "wrote $path"
}

nft_rules() {
  cat <<EOF
# Managed by $SCRIPT_NAME
table $NFT_FAMILY $NFT_NAME
delete table $NFT_FAMILY $NFT_NAME
table $NFT_FAMILY $NFT_NAME {
  chain pre {
    type filter hook prerouting priority mangle; policy accept;
    iifname != "lo" tcp flags syn tcp option maxseg size > $1 tcp option maxseg size set $1
  }
  chain post {
    type filter hook postrouting priority mangle; policy accept;
    oifname != "lo" tcp flags syn tcp option maxseg size > $1 tcp option maxseg size set $1
  }
}
EOF
}

sysctl_conf() {
  cat <<EOF
# Managed by $SCRIPT_NAME
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_base_mss = 1024
EOF
}

unit_file() {
  cat <<EOF
# Managed by $SCRIPT_NAME
[Unit]
Description=Clamp TCP MSS for VPN path MTU

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$1 -f $NFT_FILE
ExecStop=-$1 delete table $NFT_FAMILY $NFT_NAME

[Install]
WantedBy=multi-user.target
EOF
}

do_install() {
  local mss=$1 nft_bin rules
  nft_bin=$(command -v nft) || die "nft not found (apt install nftables)"
  rules=$(nft_rules "$mss")
  nft -c -f <(printf '%s\n' "$rules") || die "generated nft rules failed validation"

  write_file "$SYSCTL_FILE" "$(sysctl_conf)"
  write_file "$NFT_FILE" "$rules"
  sysctl -q -p "$SYSCTL_FILE"

  if has_systemd; then
    write_file "$UNIT_FILE" "$(unit_file "$nft_bin")"
    systemctl daemon-reload
    systemctl enable -q "$UNIT_NAME"
    systemctl restart "$UNIT_NAME"
  else
    nft -f "$NFT_FILE"
    log "warning: systemd is not running; clamp is active now but will not survive 'wsl --shutdown'."
    log "         Enable [boot] systemd=true in /etc/wsl.conf and re-run to persist it."
  fi
  log "installed with MSS $mss"
  do_status
}

do_uninstall() {
  if has_systemd && [[ -f $UNIT_FILE ]]; then
    systemctl disable -q --now "$UNIT_NAME" || true
  fi
  nft delete table "$NFT_FAMILY" "$NFT_NAME" 2>/dev/null || true
  rm -f "$UNIT_FILE" "$NFT_FILE" "$SYSCTL_FILE"
  if has_systemd; then
    systemctl daemon-reload
  fi
  sysctl -q -w net.ipv4.tcp_mtu_probing=0 net.ipv4.tcp_base_mss=1024
  log "uninstalled"
}

do_status() {
  sysctl net.ipv4.tcp_mtu_probing net.ipv4.tcp_base_mss
  if has_systemd; then
    printf '%s: enabled=%s active=%s\n' "$UNIT_NAME" \
      "$(systemctl is-enabled "$UNIT_NAME" 2>/dev/null || true)" \
      "$(systemctl is-active "$UNIT_NAME" 2>/dev/null || true)"
  fi
  nft list table "$NFT_FAMILY" "$NFT_NAME" 2>/dev/null || log "nft table '$NFT_FAMILY $NFT_NAME' is not loaded"
}

main() {
  local action=install mss=$DEFAULT_MSS
  local -a original_args=("$@")

  while (($#)); do
    case $1 in
      install | status | uninstall) action=$1 ;;
      --mss) [[ $# -ge 2 ]] || die "--mss requires a value"; mss=$2; shift ;;
      --mss=*) mss=${1#*=} ;;
      -h | --help) usage; exit 0 ;;
      *) usage >&2; exit 2 ;;
    esac
    shift
  done

  if ! [[ $mss =~ ^[0-9]+$ ]] || ((mss < 536 || mss > 1460)); then
    die "--mss must be an integer between 536 and 1460"
  fi

  if ((EUID != 0)); then
    exec sudo -- "$BASH" "$(readlink -f "$0")" "${original_args[@]}"
  fi

  case $action in
    install) do_install "$mss" ;;
    status) do_status ;;
    uninstall) do_uninstall ;;
  esac
}

main "$@"
