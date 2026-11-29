#!/system/bin/sh
# Magisk late_start：看门狗负责挂载，状态变化时通知 App。
PKG=com.rcloneandroid.rclone_android
MODDIR=${0%/*}
# shellcheck source=/dev/null
. "$MODDIR/common.sh"
SETTINGS=/data/user/0/$PKG/files/settings.json
BOOTPREF=/data/user_de/0/$PKG/files/boot_prefs.json

watchdog_running() {
  old=$(cat "$MODDIR/watchdog.pid" 2>/dev/null) || return 1
  case "$old" in ''|*[!0-9]*) return 1 ;; esac
  {
    IFS= read -r -d '' interpreter && IFS= read -r -d '' script && IFS= read -r -d '' mode
  } 2>/dev/null < "/proc/$old/cmdline" || return 1
  [ "$script" = "$MODDIR/watchdog.sh" ] && [ "$mode" = loop ]
}

start_watchdog() {
  if watchdog_running; then
    sh "$MODDIR/watchdog.sh" tick >/dev/null 2>&1 &
    return 0
  fi
  if command -v setsid >/dev/null 2>&1; then
    setsid sh "$MODDIR/watchdog.sh" loop </dev/null >/dev/null 2>&1 &
  else
    nohup sh "$MODDIR/watchdog.sh" loop >/dev/null 2>&1 &
  fi
}

restart_watchdog_if_script_changed() {
  hash=$(md5sum "$MODDIR/watchdog.sh" "$MODDIR/common.sh" "$MODDIR/net.inotify" 2>/dev/null | md5sum | awk '{print $1}')
  old=$(cat "$MODDIR/.script_hash" 2>/dev/null || true)
  if [ -n "$hash" ] && [ "$hash" = "$old" ]; then
    start_watchdog
    return 0
  fi
  if watchdog_running; then
    # 升级 v11 时也收掉旧锁检查遗留的 tr，避免它成为独立的高负载进程。
    for child in $(cat "/proc/$old/task/$old/children" 2>/dev/null); do
      [ "$(cat "/proc/$child/comm" 2>/dev/null)" = tr ] || continue
      case "$(readlink "/proc/$child/fd/0" 2>/dev/null)" in
        /proc/[0-9]*/cmdline) kill -TERM "$child" 2>/dev/null ;;
      esac
    done
    kill -TERM "$old" 2>/dev/null || true
  fi
  pkill -f 'inotifyd /data/adb/modules/rclone-android/net.inotify' 2>/dev/null || true
  # 只杀 loop，不要误杀正在执行的 tick（同脚本名）
  [ -n "$hash" ] && echo "$hash" > "$MODDIR/.script_hash"
  rm -f "$MODDIR/watchdog.pid"
  start_watchdog
}

if [ "$1" = "--now" ]; then
  restart_watchdog_if_script_changed
  exit 0
fi

n=0
while [ $n -lt 90 ]; do
  if [ "$(getprop sys.boot_completed)" = "1" ] || [ -d /sdcard/Android ]; then
    break
  fi
  n=$((n + 1))
  sleep 2
done

n=0
while [ $n -lt 45 ]; do
  if pm list packages >/dev/null 2>&1; then
    break
  fi
  n=$((n + 1))
  sleep 2
done

if ! pm path "$PKG" >/dev/null 2>&1; then
  rm -rf /data/adb/modules/rclone-android
  rm -f /data/adb/service.d/rclone-android.sh
  exit 0
fi

off=0
if [ -f "$SETTINGS" ] && grep -Eq '"startOnBoot":[[:space:]]*false' "$SETTINGS"; then
  off=1
fi
if [ -f "$BOOTPREF" ] && grep -Eq '"startOnBoot":[[:space:]]*false' "$BOOTPREF"; then
  off=1
fi
if [ "$off" -eq 1 ]; then
  exit 0
fi

# 优先等用户解锁；若模块里已有配置快照，不必干等到 CE，先挂上
n=0
while [ $n -lt 180 ]; do
  if ce_ready; then
    break
  fi
  case "$(getprop sys.user.0.ce_available)" in
    1|true)
      if ce_ready; then
        break
      fi
      ;;
  esac
  if snapshot_ready && [ $n -ge 10 ]; then
    log "用户数据未解锁，先用模块快照启动"
    break
  fi
  n=$((n + 1))
  sleep 2
done

restart_watchdog_if_script_changed
