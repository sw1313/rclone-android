#!/system/bin/sh
# Run on Android: sh mount_table_test.sh /path/to/common.sh
set -eu
. "$1"

# Supply mountinfo without entering the real mount namespace.
in_init_ns() { printf '%s\n' "$fixture"; }
fixture='1 0 0:1 / / rw - rootfs rootfs rw
2 1 0:24 /user/0 /storage rw shared:7 - tmpfs tmpfs rw
3 2 0:163 / /storage/emulated/0/Cloud/NAS rw - fuse.rclone NAS: rw
4 2 0:211 / /storage/emulated rw - fuse /dev/fuse rw
5 4 0:164 / /storage/emulated/0/Cloud/Live rw - fuse.rclone NAS: rw
6 1 0:164 / /mnt/rclone/live rw - fuse.rclone NAS: rw
7 1 0:165 / /mnt/rclone/live-other rw - fuse.rclone NAS: rw
8 1 0:164 / /unusual/bind rw - fuse.rclone NAS: rw
9 4 0:166 / /storage/emulated/0/Cloud/My\040Drive rw - fuse.rclone OTHER: rw
10 3 0:167 / /storage/emulated/0/Cloud/NAS/child rw - fuse.rclone OTHER: rw'

assert_equal() {
  if [ "$1" != "$2" ]; then
    printf 'FAIL %s: expected <%s>, got <%s>\n' "$3" "$2" "$1"
    exit 1
  fi
}
assert_equal "$(profile_mountpoints stale /storage/emulated/0/Cloud/NAS)" '' hidden-storage
assert_equal "$(profile_mountpoints child /storage/emulated/0/Cloud/NAS/child)" '' hidden-parent
assert_equal "$(profile_mountpoints live /storage/emulated/0/Cloud/Live)" '/unusual/bind
/mnt/rclone/live
/storage/emulated/0/Cloud/Live' filesystem-binds
assert_equal "$(profile_mountpoints absent /storage/emulated/0/Cloud/Missing)" '' no-prefix-match
assert_equal "$(profile_mountpoints spaces "/storage/emulated/0/Cloud/My Drive")" '/storage/emulated/0/Cloud/My\040Drive' escaped-space
fixture='1 0 0:1 / / rw - rootfs rootfs rw
2 1 0:24 /user/0 /storage rw - tmpfs tmpfs rw
3 2 0:211 / /storage/emulated rw - fuse /dev/fuse rw
4 3 0:163 / /storage/emulated/0/Cloud/NAS rw - fuse.rclone NAS: rw
5 1 0:163 / /mnt/installer/0/emulated/0/Cloud/NAS rw - fuse.rclone NAS: rw'
assert_equal "$(profile_mountpoints orphan /storage/emulated/0/Cloud/NAS)" '/mnt/installer/0/emulated/0/Cloud/NAS
/storage/emulated/0/Cloud/NAS' missing-primary
fixture='1 0 0:1 / / rw - rootfs rootfs rw
2 1 0:163 / /mnt/rclone/stack rw - fuse.rclone NAS: rw
3 2 0:24 / /mnt/rclone/stack rw - tmpfs tmpfs rw'
assert_equal "$(profile_mountpoints stack /storage/emulated/0/Cloud/NAS)" '' same-path-overlay
echo 'PASS: 7 mount-table regression cases'
