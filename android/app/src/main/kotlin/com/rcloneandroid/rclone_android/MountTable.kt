package com.rcloneandroid.rclone_android

/** Excludes mounts hidden by a later mount over an ancestor directory. */
internal object MountTable {
    private data class Entry(
        val id: String,
        val parent: String,
        val path: String,
        val type: String,
        val source: String,
        val order: Int,
    )

    fun visibleMounts(mountInfo: String): String {
        val entries = mountInfo.lineSequence().mapIndexedNotNull { index, line ->
            val fields = line.split(' ')
            val separator = fields.indexOf("-")
            if (separator < 6 || fields.size <= separator + 2) return@mapIndexedNotNull null
            Entry(fields[0], fields[1], fields[4], fields[separator + 1], fields[separator + 2], index)
        }.toList()
        val byId = entries.associateBy { it.id }
        val siblings = entries.groupBy { it.parent }
        val visibility = mutableMapOf<String, Boolean>()
        fun visible(entry: Entry): Boolean = visibility.getOrPut(entry.id) {
            val parent = byId[entry.parent]
            (parent == null || visible(parent)) && siblings[entry.parent].orEmpty().none {
                it.id != entry.id && (
                    entry.path.startsWith("${it.path}/") ||
                        (entry.path == it.path && it.order > entry.order)
                    )
            }
        }
        return entries.filter { entry ->
            visible(entry) && siblings[entry.id].orEmpty().none { it.path == entry.path }
        }.joinToString("\n") { "${it.source} ${it.path} ${it.type}" }
    }
}
