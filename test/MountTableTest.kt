package com.rcloneandroid.rclone_android

fun main() {
    val fixture = """
        1 0 0:1 / / rw - rootfs rootfs rw
        2 1 0:24 /user/0 /storage rw shared:7 - tmpfs tmpfs rw
        3 2 0:163 / /storage/emulated/0/Cloud/NAS rw - fuse.rclone NAS: rw
        4 2 0:211 / /storage/emulated rw - fuse /dev/fuse rw
        5 4 0:164 / /storage/emulated/0/Cloud/Live rw - fuse.rclone NAS: rw
        6 3 0:165 / /storage/emulated/0/Cloud/NAS/child rw - fuse.rclone OTHER: rw
        7 4 0:166 / /storage/emulated/0/Cloud/My\040Drive rw - fuse.rclone OTHER: rw
    """.trimIndent()
    val visible = MountTable.visibleMounts(fixture)
    check("Cloud/NAS" !in visible) { "A covered mount or its descendant was counted as live" }
    check("NAS: /storage/emulated/0/Cloud/Live fuse.rclone" in visible)
    check("OTHER: /storage/emulated/0/Cloud/My\\040Drive fuse.rclone" in visible)
    val orphan = """
        1 0 0:1 / / rw - rootfs rootfs rw
        2 1 0:163 / /mnt/installer/0/emulated/0/Cloud/NAS rw - fuse.rclone NAS: rw
    """.trimIndent()
    check("fuse.rclone" in MountTable.visibleMounts(orphan))
    val stacked = """
        1 0 0:1 / / rw - rootfs rootfs rw
        2 1 0:163 / /mnt/rclone/stack rw - fuse.rclone NAS: rw
        3 2 0:24 / /mnt/rclone/stack rw - tmpfs tmpfs rw
    """.trimIndent()
    check("fuse.rclone" !in MountTable.visibleMounts(stacked))
    check("tmpfs /mnt/rclone/stack tmpfs" in MountTable.visibleMounts(stacked))
    check(MountTable.visibleMounts("malformed\n").isEmpty())
    println("PASS: Kotlin mount visibility regression cases")
}
