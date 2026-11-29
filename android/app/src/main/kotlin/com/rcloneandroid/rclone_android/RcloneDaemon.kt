package com.rcloneandroid.rclone_android

import android.content.Context
import android.content.SharedPreferences
import android.os.SystemClock
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.util.UUID
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit

object RcloneDaemon {
    private const val PREFS = "rclone_rcd"
    private const val KEY_USER = "user"
    private const val KEY_PASS = "pass"
    private const val KEY_PORT = "port"

    @Volatile
    private var process: Process? = null
    private val lifecycle = ScheduledThreadPoolExecutor(1).apply { removeOnCancelPolicy = true }
    private var idleStop: ScheduledFuture<*>? = null
    private var idleGeneration = 0
    private var visibleActivity: Context? = null
    private var requested = false
    private var operations = 0

    val port: Int get() = prefs().getInt(KEY_PORT, 5572)
    val user: String get() = prefs().getString(KEY_USER, "rclone") ?: "rclone"
    val pass: String get() = prefs().getString(KEY_PASS, "") ?: ""
    val url: String get() = "http://127.0.0.1:$port/"

    private fun prefs(): SharedPreferences {
        return RcloneApp.instance.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    }

    @Synchronized
    fun ensureCredentials() {
        val p = prefs()
        if (p.getString(KEY_PASS, "").isNullOrEmpty()) {
            p.edit()
                .putString(KEY_USER, "rclone")
                .putString(KEY_PASS, UUID.randomUUID().toString().replace("-", "").take(20))
                .putInt(KEY_PORT, 5572)
                .apply()
        }
    }

    fun isPortOpen(): Boolean {
        return try {
            Socket().use { socket ->
                socket.connect(InetSocketAddress("127.0.0.1", port), 400)
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    fun isRunning(): Boolean = process?.isAlive == true && isPortOpen()

    fun setActivityVisible(activity: Context, visible: Boolean) {
        val app = activity.applicationContext
        lifecycle.execute {
            synchronized(this) {
                if (visible) {
                    visibleActivity = activity
                    cancelIdleStop()
                    if (requested && !isRunning()) {
                        runCatching { startProcess(app) }.onFailure {
                            EventHub.log("error", "恢复 rclone 服务失败：${it.message}")
                        }
                    }
                } else if (visibleActivity === activity) {
                    visibleActivity = null
                    scheduleIdleStop()
                }
            }
        }
    }

    @Synchronized
    fun start(context: Context): Map<String, Any?> {
        requested = true
        try {
            startProcess(context)
            return status()
        } finally {
            scheduleIdleStop()
        }
    }

    @Synchronized
    fun acquire(context: Context) {
        cancelIdleStop()
        try {
            startProcess(context)
            operations++
        } catch (e: Exception) {
            scheduleIdleStop()
            throw e
        }
    }

    @Synchronized
    fun release() {
        check(operations > 0)
        operations--
        scheduleIdleStop()
    }

    @Synchronized
    fun replaceConfig(context: Context, content: String) {
        check(operations == 0) { "请在当前文件操作结束后再导入配置" }
        val restart = isRunning()
        if (restart) stopProcess()
        AppPaths(context).configFile.writeText(content)
        if (restart && visibleActivity != null) startProcess(context)
        scheduleIdleStop()
    }

    private fun cancelIdleStop() {
        idleGeneration++
        idleStop?.cancel(false)
        idleStop = null
    }

    private fun scheduleIdleStop() {
        if (visibleActivity != null || operations != 0 || process == null || idleStop != null) return
        val generation = idleGeneration
        idleStop = lifecycle.schedule({
            synchronized(this) {
                if (generation == idleGeneration && visibleActivity == null && operations == 0) {
                    idleStop = null
                    stopProcess()
                }
            }
        }, 15, TimeUnit.SECONDS)
    }

    private fun startProcess(context: Context) {
        val paths = AppPaths(context)
        paths.ensureDirs()
        ensureCredentials()
        if (!paths.rcloneBin.exists()) {
            throw IllegalStateException("rclone 二进制不存在")
        }
        if (isRunning()) return
        if (process != null) stopProcess()
        stopStale(paths)
        check(!isPortOpen()) { "rclone 控制端口已被占用" }
        val log = File(paths.logsDir, "rcd.log")
        log.writeText("")
        val builder = ProcessBuilder(
            paths.rcloneBin.absolutePath,
            "rcd",
            "--rc-addr=127.0.0.1:$port",
            "--rc-user=$user",
            "--rc-pass=$pass",
            "--config=${paths.configFile.absolutePath}",
            "--cache-dir=${paths.vfsCacheDir.absolutePath}",
            "--log-level=INFO",
        )
        builder.directory(paths.filesDir)
        builder.redirectErrorStream(true)
        builder.redirectOutput(ProcessBuilder.Redirect.appendTo(log))
        builder.environment()["HOME"] = paths.filesDir.absolutePath
        builder.environment()["PATH"] = "${paths.binDir.absolutePath}:/system/bin:/system/xbin"
        builder.environment()["RCLONE_CONFIG"] = paths.configFile.absolutePath
        val started = builder.start()
        process = started
        val pid = runCatching {
            Process::class.java.methods.firstOrNull { it.name == "pid" }?.invoke(started)
        }.getOrNull()
        if (pid != null) {
            paths.rcdPidFile.writeText(pid.toString())
        }
        val ok = waitForPort(12_000)
        if (!ok) {
            val tail = if (log.exists()) log.readText().trim().takeLast(500) else ""
            val reason = if (tail.contains("panic:", ignoreCase = true)) {
                "rclone 进程异常退出"
            } else {
                "rclone rcd 启动超时"
            }
            stopProcess()
            throw IllegalStateException("$reason $tail".trim())
        }
        EventHub.log("info", "rclone rcd 已启动 $url")
        EventHub.emit(mapOf("type" to "daemon", "running" to true))
    }

    @Synchronized
    fun stop() {
        check(operations == 0) { "仍有文件操作正在进行" }
        requested = false
        cancelIdleStop()
        stopProcess()
    }

    private fun stopProcess() {
        val child = process ?: return
        if (child.isAlive) {
            child.destroy()
            if (!child.waitFor(1, TimeUnit.SECONDS)) {
                child.destroyForcibly()
                check(child.waitFor(1, TimeUnit.SECONDS)) { "rclone rcd 未能退出" }
            }
        }
        process = null
        AppPaths(RcloneApp.instance).rcdPidFile.delete()
        EventHub.log("info", "rclone rcd 已停止")
        EventHub.emit(mapOf("type" to "daemon", "running" to false))
    }

    fun status(): Map<String, Any?> {
        ensureCredentials()
        return mapOf(
            "rcdRunning" to isRunning(),
            "rcdUrl" to url,
            "rcdUser" to user,
            "rcdPass" to pass,
            "rcdPort" to port,
        )
    }

    private fun waitForPort(timeoutMs: Long): Boolean {
        val deadline = SystemClock.elapsedRealtime() + timeoutMs
        while (SystemClock.elapsedRealtime() < deadline) {
            if (isRunning()) return true
            if (process?.isAlive == false) return false
            Thread.sleep(200)
        }
        return isRunning()
    }

    private fun stopStale(paths: AppPaths) {
        val pid = paths.rcdPidFile.takeIf { it.isFile }?.readText()?.trim()?.toIntOrNull()
        if (pid != null && pid > 0) {
            val cmdline = runCatching {
                File("/proc/$pid/cmdline").inputStream().use {
                    val bytes = ByteArray(4096)
                    val count = it.read(bytes)
                    if (count > 0) String(bytes, 0, count).split('\u0000') else emptyList()
                }
            }.getOrDefault(emptyList())
            if (cmdline.getOrNull(0) == paths.rcloneBin.absolutePath && cmdline.getOrNull(1) == "rcd") {
                android.os.Process.killProcess(pid)
                val deadline = SystemClock.elapsedRealtime() + 1000
                while (isPortOpen() && SystemClock.elapsedRealtime() < deadline) Thread.sleep(50)
            }
        }
        paths.rcdPidFile.delete()
    }
}
