#!/system/bin/sh
# 模块公共函数。由 watchdog.sh / service.sh source。
PKG=com.rcloneandroid.rclone_android
MODDIR=${MODDIR:-/data/adb/modules/rclone-android}
FILES=/data/user/0/$PKG/files
EXPORT=$FILES/module
STATE=$EXPORT/state.conf
CMD_FILE=$MODDIR/cmd
LOG=$MODDIR/watchdog.log
SKIP_MOUNT=$MODDIR/skip_mount
SKIP_UNMOUNT=$MODDIR/skip_unmount
HELPER=/data/local/tmp/rclone-android
FUSE_ROOT=/mnt/rclone
SNAPSHOT=$MODDIR/export
CONFIG_SRC=

log() {
  ts=$(date '+%H:%M:%S' 2>/dev/null || echo --)
  line="$ts [module] $*"
  mkdir -p "$MODDIR" 2>/dev/null
  echo "$line" >> "$LOG"
  if [ -d "$FILES/logs" ]; then
    echo "$line" >> "$FILES/logs/app.log" 2>/dev/null || true
  fi
}

rotate_log() {
  [ -f "$LOG" ] || return 0
  sz=$(wc -c < "$LOG" 2>/dev/null || echo 0)
  if [ "$sz" -gt 200000 ] 2>/dev/null; then
    tail -c 80000 "$LOG" > "$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG"
  fi
}

kv() {
  # kv FILE KEY
  [ -f "$1" ] || return 0
  grep -m1 "^$2=" "$1" 2>/dev/null | cut -d= -f2- | tr -d '\r'
}

lower() {
  printf '%s' "$1" | tr 'A-Z' 'a-z'
}

load_paths() {
  if [ -f "$STATE" ]; then
    FILES=$(kv "$STATE" files_dir)
    [ -n "$FILES" ] || FILES=/data/user/0/$PKG/files
    EXPORT=$FILES/module
    STATE=$EXPORT/state.conf
  fi
}

# 开机后 CE 存储要等用户解锁才可读。解锁前规则和 rclone.conf 都不在。
ce_ready() {
  load_paths
  [ -f "$STATE" ] || return 1
  [ -f "$FILES/rclone.conf" ] || return 1
  grep -qx 'active_rules=0' "$STATE" || ls "$EXPORT/rules"/*.conf >/dev/null 2>&1
}

snapshot_ready() {
  [ -f "$SNAPSHOT/state.conf" ] || return 1
  [ -f "$SNAPSHOT/rclone.conf" ] || return 1
  grep -qx 'active_rules=0' "$SNAPSHOT/state.conf" || ls "$SNAPSHOT/rules"/*.conf >/dev/null 2>&1
}

automatic_rules_off() {
  grep -Eq '^(active_rules|wifi_monitor|prefer_real_mount)=0$' "$1" 2>/dev/null
}

copy_snapshot_file() {
  cmp -s "$1" "$2" && return 0
  cp "$1" "$2.tmp.$$" && chmod 600 "$2.tmp.$$" && mv -f "$2.tmp.$$" "$2"
}

sync_snapshot() (
  umask 077
  [ -f "$STATE" ] || return 1
  [ -f "$FILES/rclone.conf" ] || return 1
  [ -d "$EXPORT/rules" ] && [ -d "$EXPORT/profiles" ] || return 1
  mkdir -p "$SNAPSHOT/rules" "$SNAPSHOT/profiles" || return 1
  copy_snapshot_file "$FILES/rclone.conf" "$SNAPSHOT/rclone.conf" || return 1
  for group in rules profiles; do
    for src in "$EXPORT/$group/"*.conf; do
      [ -f "$src" ] || continue
      copy_snapshot_file "$src" "$SNAPSHOT/$group/${src##*/}" || return 1
    done
    for dest in "$SNAPSHOT/$group/"*.conf; do
      [ -f "$dest" ] && [ ! -f "$EXPORT/$group/${dest##*/}" ] && rm -f "$dest"
    done
  done
  if [ -f "$EXPORT/vpn_aliases" ]; then
    copy_snapshot_file "$EXPORT/vpn_aliases" "$SNAPSHOT/vpn_aliases" || return 1
  elif [ -f "$SNAPSHOT/vpn_aliases" ]; then
    rm -f "$SNAPSHOT/vpn_aliases"
  fi
  copy_snapshot_file "$STATE" "$SNAPSHOT/state.conf"
)

# 解锁前用 /data/adb 里的快照；解锁后改回应用目录并刷新快照。
resolve_config() {
  load_paths
  if ce_ready; then
    CONFIG_SRC=ce
    sync_snapshot || true
    return 0
  fi
  if snapshot_ready; then
    FILES=$MODDIR/cache
    mkdir -p "$FILES/logs" "$FILES/vfs"
    EXPORT=$SNAPSHOT
    STATE=$SNAPSHOT/state.conf
    CONFIG_SRC=snapshot
    return 0
  fi
  CONFIG_SRC=none
  return 1
}

mount_cache_dir() {
  cache=$(kv "$STATE" files_dir)
  [ -n "$cache" ] || cache=$FILES
  if [ -r "$cache/rclone.conf" ]; then
    printf '%s' "$cache"
    return 0
  fi
  if [ -r "$SNAPSHOT/rclone.conf" ]; then
    mkdir -p "$MODDIR/cache/vfs" "$MODDIR/cache/logs"
    printf '%s' "$MODDIR/cache"
    return 0
  fi
  printf '%s' "$cache"
}

mount_rclone_conf() {
  cache=$(kv "$STATE" files_dir)
  [ -n "$cache" ] || cache=$FILES
  if [ -r "$cache/rclone.conf" ]; then
    printf '%s' "$cache/rclone.conf"
    return 0
  fi
  if [ -r "$SNAPSHOT/rclone.conf" ]; then
    printf '%s' "$SNAPSHOT/rclone.conf"
    return 0
  fi
  printf '%s' "$cache/rclone.conf"
}

wifi_cmd_status() {
  if [ "${WIFI_STATUS+x}" = x ]; then
    printf '%s\n' "$WIFI_STATUS"
  else
    cmd wifi status 2>/dev/null
  fi
}

# AOSP：只有这一行表示 supplicant 已 COMPLETED，比 iw/MLO 稳
wifi_connected_line() {
  wifi_cmd_status | sed -n 's/^Wifi is connected to "\(.*\)"$/\1/p' | head -n 1
}

ssid_usable() {
  case "$1" in
    ""|"<unknown ssid>"|"<none>"|"0x"|"unknown"|"null") return 1 ;;
  esac
  return 0
}

current_ssid() {
  ssid=$(wifi_connected_line)
  if ssid_usable "$ssid"; then
    printf '%s' "$ssid"
    return 0
  fi
  return 1
}

wifi_radio_on() {
  ! wifi_cmd_status | grep -q '^Wifi is disabled'
}

wifi_iface_up() {
  for d in wlan0 wlan1 wifi0; do
    [ -d /sys/class/net/$d ] || continue
    st=$(cat /sys/class/net/$d/operstate 2>/dev/null || true)
    [ "$st" = "up" ] && return 0
  done
  return 1
}

wifi_has_ip() {
  # box_for_magisk：wlan 上要有 IPv4 才算连上，避免开关瞬间的假连接
  for d in wlan0 wlan1 wifi0; do
    [ -d /sys/class/net/$d ] || continue
    if ip -4 addr show "$d" 2>/dev/null | grep -q 'inet '; then
      return 0
    fi
  done
  return 1
}

wifi_associated() {
  wifi_radio_on || return 1
  wifi_iface_up || return 1
  wifi_has_ip || return 1
  ssid=$(wifi_connected_line)
  ssid_usable "$ssid"
}

# connected：已关联；disabled：无线关闭；offline：开着但没连上（数据网）；starting：还在关联
wifi_link_state() {
  if wifi_associated; then
    printf '%s' connected
    return 0
  fi
  if ! wifi_radio_on; then
    printf '%s' disabled
    return 0
  fi
  if wifi_cmd_status | grep -q '^Wifi is not connected'; then
    printf '%s' offline
    return 0
  fi
  printf '%s' starting
}

vpn_ifaces() {
  # tunl0 是内核 IPIP，不是 VpnService
  if [ -d /sys/class/net ]; then
    ls /sys/class/net | grep -E '^(tun|tap|wg|ppp|utun)[0-9]+$|^tailscale[0-9]+$' 2>/dev/null
  fi
}

is_generic_vpn_iface() {
  case "$1" in
    tun[0-9]*|tap[0-9]*|wg[0-9]*|ppp[0-9]*|utun[0-9]*) return 0 ;;
    tailscale[0-9]*) [ "$1" != "tailscale" ] && return 0 ;;
  esac
  return 1
}

vpn_dump_pkg() {
  dump=$1
  [ -n "$dump" ] || return 0
  type=$(printf '%s\n' "$dump" | sed -n 's/^[[:space:]]*Active vpn type: //p' | head -n 1)
  pkg=$(printf '%s\n' "$dump" | sed -n 's/^[[:space:]]*Active package name: //p' | head -n 1)
  [ -n "$pkg" ] || pkg=$(printf '%s\n' "$dump" | sed -n 's/^[[:space:]]*[0-9][0-9]*: //p' | head -n 1)
  iface=$(printf '%s\n' "$2" | head -n 1)
  # type -1 = 当前没走 VpnService；有 tun 时仍用已登记的包名区分是谁建的
  if [ -z "$iface" ]; then
    case "$type" in
      ""|-1) return 0 ;;
    esac
  fi
  [ -n "$pkg" ] || [ -n "$iface" ] || return 0
  printf '%s\t%s\n' "$pkg" "$iface"
}

# up：dumpsys 已给出包名；down：明确没有 VpnService；starting：有网卡但还不知道是谁
vpn_link_state() {
  dump=$(dumpsys vpn_management 2>/dev/null) || true
  if [ -z "$dump" ]; then
    printf '%s' starting
    return 0
  fi
  rec=$(vpn_dump_pkg "$dump" "$(vpn_ifaces)")
  if [ -z "$rec" ]; then
    printf '%s' down
    return 0
  fi
  pkg=$(printf '%s' "$rec" | cut -f1)
  if [ -n "$pkg" ]; then
    printf '%s' up
    return 0
  fi
  printf '%s' starting
}

vpn_alias_names() {
  pkg=$1
  [ -n "$pkg" ] || return 0
  if [ -f "$EXPORT/vpn_aliases" ]; then
    while IFS='|' read -r p label; do
      [ "$p" = "$pkg" ] || continue
      [ -n "$label" ] && printf '%s\n' "$label"
    done < "$EXPORT/vpn_aliases"
  fi
  case "$pkg" in
    com.tailscale.ipn) printf '%s\n' Tailscale ;;
    com.follow.clash) printf '%s\n' FlClash Clash ;;
  esac
}

vpn_names() {
  rec=$1
  if [ -n "$rec" ]; then
    pkg=$(printf '%s' "$rec" | cut -f1)
    iface=$(printf '%s' "$rec" | cut -f2)
    if [ -n "$pkg" ]; then
      printf '%s\n' "$pkg"
      vpn_alias_names "$pkg"
      return 0
    fi
    [ -n "$iface" ] && printf '%s\n' "$iface"
    return 0
  fi
  printf '%s\n' "$2"
}

vpn_text() {
  rec=$1
  pkg=$(printf '%s' "$rec" | cut -f1)
  iface=$(printf '%s' "$rec" | cut -f2)
  if [ -n "$pkg" ]; then
    printf '%s' "$pkg"
  elif [ -n "$iface" ]; then
    printf '%s' "$iface"
  else
    printf '%s' "$2" | tr '\n' ' '
  fi
}

is_any_token() {
  t=$(lower "$1")
  [ "$t" = "*" ] || [ "$t" = "any" ]
}

token_kind() {
  t=$(lower "$1")
  if [ -z "$t" ]; then
    printf '%s' empty
  elif is_any_token "$t"; then
    printf '%s' any
  else
    printf '%s' named
  fi
}

match_ssid() {
  need=$(lower "$1")
  item=$(lower "$2")
  is_any_token "$need" && return 0
  [ -z "$need" ] && return 1
  [ -z "$item" ] && return 1
  [ "$need" = "$item" ]
}

match_vpn() {
  need=$(lower "$1")
  item=$(lower "$2")
  is_any_token "$need" && return 0
  [ -z "$need" ] && return 1
  [ -z "$item" ] && return 1
  [ "$need" = "$item" ] && return 0
  if is_generic_vpn_iface "$need"; then
    return 1
  fi
  # 只允许「当前值包含规则片段」，禁止反向（避免 tun0 命中整段摘要）
  case "$item" in *"$need"*) return 0 ;; esac
  return 1
}

match_token() {
  match_vpn "$1" "$2"
}

in_init_ns() {
  if [ -r /proc/1/ns/mnt ] && command -v nsenter >/dev/null 2>&1; then
    nsenter -t 1 -m -- "$@"
  else
    "$@"
  fi
}

notify_app() {
  am broadcast -a com.rcloneandroid.rclone_android.REFRESH_STATUS \
    -n "$PKG/.StatusRefreshReceiver" --receiver-foreground >/dev/null 2>&1 || true
}

wifi_clause() {
  # wifi_clause TRIGGER TARGET  → prints active|known
  trigger=$(lower "$1")
  target=$2
  ssid=$CUR_SSID
  any=0
  t=$(lower "$target")
  if is_any_token "$t"; then
    any=1
  fi
  if [ "$any" -eq 1 ]; then
    if [ "$WIFI_UP" -eq 1 ]; then
      matched=1
    else
      matched=0
    fi
    known=1
  else
    matched=0
    if [ -n "$ssid" ] && match_ssid "$target" "$ssid"; then
      matched=1
    fi
    if [ "$WIFI_UP" -eq 0 ]; then
      known=1
    elif [ -n "$ssid" ]; then
      known=1
    else
      known=0
    fi
  fi
  if [ "$trigger" = "disconnect" ]; then
    if [ "$matched" -eq 0 ] && [ "$known" -eq 1 ]; then
      active=1
    else
      active=0
    fi
  else
    active=$matched
  fi
  printf '%s|%s' "$active" "$known"
}

vpn_clause() {
  trigger=$(lower "$1")
  target=$2
  matched=0
  if [ -z "$CUR_VPN_NAMES" ]; then
    matched=0
  else
    t=$(lower "$target")
    if is_any_token "$t"; then
      matched=1
    elif [ -z "$t" ]; then
      matched=0
    else
      while IFS= read -r n; do
        [ -n "$n" ] || continue
        if match_vpn "$target" "$n"; then
          matched=1
          break
        fi
      done <<EOF
$CUR_VPN_NAMES
EOF
    fi
  fi
  if [ "$trigger" = "disconnect" ]; then
    if [ "$matched" -eq 0 ]; then
      active=1
    else
      active=0
    fi
  else
    active=$matched
  fi
  printf '%s|1' "$active"
}

# vold can mount a fresh emulated-storage filesystem over old rclone binds.
# Those hidden entries cannot be reached by umount(path), and are not live
# mounts at that path. Follow mount parent IDs instead of trusting mounts text.
visible_mountinfo() {
  in_init_ns cat /proc/self/mountinfo 2>/dev/null | awk '
    function visible(i, p, j) {
      if (i in checked) return checked[i]
      p=parent[i]
      if (p in row && !visible(p)) return checked[i]=0
      for (j in row) {
        if (j == i || parent[j] != p) continue
        if (index(path[i], path[j] "/") == 1 ||
            (path[i] == path[j] && order[j] > order[i])) return checked[i]=0
      }
      return checked[i]=1
    }
    { row[$1]=$0; parent[$1]=$2; path[$1]=$5; order[$1]=NR; ids[NR]=$1 }
    END {
      for (n=1; n<=NR; n++) {
        i=ids[n]
        if (!visible(i)) continue
        covered=0
        for (j in row) if (parent[j] == i && path[j] == path[i]) covered=1
        if (!covered) print row[i]
      }
    }
  '
}

is_fuse_mounted() {
  id=$1
  visible_mountinfo | awk -v p="$FUSE_ROOT/$id" '$5 == p { found=1 } END { exit !found }'
}

# Find a profile's FUSE filesystem even after its original mount was detached.
# mountinfo's device number also identifies propagated binds on newer Androids.
# Print escaped paths so spaces survive the shell read loop.
profile_mountpoints() (
  id=$1
  local_path=${2:-$(kv "$EXPORT/profiles/$id.conf" local)}
  rel=$(relative_emulated "$local_path")
  visible_mountinfo | awk \
    -v fuse="$FUSE_ROOT/$id" -v dest="${local_path%/}" -v rel="$rel" '
    function decode(p) {
      gsub(/\\040/, " ", p)
      gsub(/\\011/, "\t", p)
      return p
    }
    {
      rclone = 0
      for (j=7; j<=NF; j++) {
        if ($j == "-") {
          rclone = ($(j+1) == "fuse.rclone")
          break
        }
      }
      if (!rclone) next
      n++
      devices[n]=$3
      paths[n]=$5
      p=decode($5)
      match_path=(p == fuse || (dest != "" && p == dest))
      if (rel != "") {
        match_path=match_path || p == "/storage/emulated/0/" rel ||
          p == "/mnt/user/0/emulated/0/" rel ||
          p == "/mnt/androidwritable/0/emulated/0/" rel ||
          p == "/mnt/installer/0/emulated/0/" rel ||
          p == "/mnt/runtime/write/emulated/0/" rel ||
          p == "/mnt/runtime/read/emulated/0/" rel ||
          p == "/mnt/runtime/default/emulated/0/" rel
      }
      if (match_path) selected[$3]=1
    }
    END {
      for (i=n; i>0; i--) if (selected[devices[i]]) print paths[i]
    }
  '
)

is_profile_mounted() {
  [ -n "$(profile_mountpoints "$1")" ]
}

# Shared by the module and the app's non-module unmount path.
unmount_profile() (
  id=$1
  local_path=${2:-$(kv "$EXPORT/profiles/$id.conf" local)}
  targets=$(profile_mountpoints "$id" "$local_path")
  pidf=$FUSE_ROOT/$id.pid
  if [ -f "$pidf" ]; then
    kill -9 "$(cat "$pidf")" 2>/dev/null || true
    rm -f "$pidf"
  fi
  pkill -9 -f "$FUSE_ROOT/$id([[:space:]]|$)" 2>/dev/null || true
  printf '%s\n' "$targets" | while IFS= read -r mp; do
    [ -n "$mp" ] || continue
    mp=$(printf '%b' "$mp")
    in_init_ns umount -l "$mp" 2>/dev/null || true
  done
  if [ -n "$(profile_mountpoints "$id" "$local_path")" ]; then
    return 1
  fi
)

list_live_ids() {
  {
  visible_mountinfo | awk -v p="$FUSE_ROOT/" '
    index($5, p) == 1 {
      id=$5
      sub("^" p, "", id)
      sub("/.*", "", id)
      if (id != "" && id != "bin") print id
    }
  '
  for conf in "$EXPORT/profiles/"*.conf; do
    [ -f "$conf" ] || continue
    id=${conf##*/}
    id=${id%.conf}
    is_profile_mounted "$id" && echo "$id"
  done
  } | sort -u
}

in_list_file() {
  [ -f "$1" ] || return 1
  grep -qxF "$2" "$1" 2>/dev/null
}

add_list_file() {
  mkdir -p "$MODDIR"
  touch "$1"
  if ! grep -qxF "$2" "$1" 2>/dev/null; then
    echo "$2" >> "$1"
  fi
}

del_list_file() {
  [ -f "$1" ] || return 0
  tmp=$1.tmp
  grep -vxF "$2" "$1" > "$tmp" 2>/dev/null || true
  mv "$tmp" "$1"
}

escape_cgroup() {
  pid=$1
  [ -n "$pid" ] || return 0
  [ -d "/proc/$pid" ] || return 0
  if [ -w /sys/fs/cgroup/cgroup.procs ]; then
    echo "$pid" > /sys/fs/cgroup/cgroup.procs 2>/dev/null || true
  fi
  if [ -w /sys/fs/cgroup/memory/cgroup.procs ]; then
    echo "$pid" > /sys/fs/cgroup/memory/cgroup.procs 2>/dev/null || true
  fi
  if [ -w /dev/memcg/cgroup.procs ]; then
    echo "$pid" > /dev/memcg/cgroup.procs 2>/dev/null || true
  fi
}

install_binary() {
  src=$1
  dest=$2
  [ -f "$src" ] || return 1
  # 换 APK 时安装路径会变化，同尺寸的新 ELF 也需要替换。
  identity=$(stat -c '%i:%s:%Y' "$src") || return 1
  identity="$src:$identity"
  if [ -x "$dest" ] && [ -f "$dest.source" ] && [ "$(cat "$dest.source")" = "$identity" ]; then
    return 0
  fi
  cp "$src" "$dest.tmp.$$" && chmod 755 "$dest.tmp.$$" && mv -f "$dest.tmp.$$" "$dest" || return 1
  printf '%s\n' "$identity" > "$dest.source"
}

prepare_bins() {
  load_paths
  rclone=$(kv "$STATE" rclone_bin)
  fuse=$(kv "$STATE" fusermount_bin)
  mkdir -p "$MODDIR/bin" "$HELPER" "$FUSE_ROOT/bin"
  if [ -n "$rclone" ] && [ -f "$rclone" ]; then
    install_binary "$rclone" "$MODDIR/bin/rclone" || { RCLONE=; return 1; }
  fi
  if [ -n "$fuse" ] && [ -f "$fuse" ]; then
    for target in "$MODDIR/bin/fusermount" "$HELPER/fusermount" "$HELPER/fusermount3"; do
      install_binary "$fuse" "$target" || { RCLONE=; return 1; }
    done
  fi
  if [ -x "$MODDIR/bin/rclone" ]; then
    RCLONE=$MODDIR/bin/rclone
  elif [ -n "$rclone" ] && [ -f "$rclone" ]; then
    RCLONE=$rclone
  else
    RCLONE=
  fi
  export PATH=$HELPER:$MODDIR/bin:/system/bin:/system/xbin:$PATH
}

relative_emulated() {
  p=$1
  p=${p%/}
  case "$p" in
    /storage/emulated/0/*) echo "${p#/storage/emulated/0/}" ;;
    /sdcard/*) echo "${p#/sdcard/}" ;;
    /data/media/0/*) echo "${p#/data/media/0/}" ;;
    /mnt/user/0/emulated/0/*) echo "${p#/mnt/user/0/emulated/0/}" ;;
    *) echo "" ;;
  esac
}
