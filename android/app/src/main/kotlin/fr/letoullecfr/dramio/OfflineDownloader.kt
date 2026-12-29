package fr.letoullecfr.dramio

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

private class CancelledException : Exception("cancelled")

private class DownloadTask {
    @Volatile var cancelled = false
    @Volatile var conn: HttpURLConnection? = null
}

class OfflineDownloader private constructor(private val channel: MethodChannel) {
    companion object {
        private const val UA = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36"
        private val tasks = ConcurrentHashMap<String, DownloadTask>()

        fun register(messenger: BinaryMessenger) {
            val channel = MethodChannel(messenger, "dramio/downloads")
            val instance = OfflineDownloader(channel)
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "download" -> {
                        val id = call.argument<String>("id") ?: ""
                        val url = call.argument<String>("url") ?: ""
                        val dirPath = call.argument<String>("dir") ?: ""
                        if (id.isEmpty() || url.isEmpty() || dirPath.isEmpty()) {
                            result.error("bad_args", "Paramètres manquants", null)
                            return@setMethodCallHandler
                        }
                        if (tasks.containsKey(id)) {
                            result.success(mapOf("ok" to false, "error" to "Téléchargement déjà en cours"))
                            return@setMethodCallHandler
                        }
                        val task = DownloadTask()
                        tasks[id] = task
                        val handler = Handler(Looper.getMainLooper())
                        thread {
                            val res = try {
                                instance.runDownload(id, url, File(dirPath), task)
                            } catch (e: CancelledException) {
                                mapOf<String, Any>("ok" to false, "cancelled" to true)
                            } catch (e: Exception) {
                                mapOf<String, Any>("ok" to false, "error" to (e.message ?: "Erreur de téléchargement"))
                            } finally {
                                tasks.remove(id)
                            }
                            handler.post { result.success(res) }
                        }
                    }
                    "cancel" -> {
                        val id = call.argument<String>("id") ?: ""
                        val task = tasks[id]
                        if (task != null) {
                            task.cancelled = true
                            try { task.conn?.disconnect() } catch (_: Exception) {}
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun postProgress(id: String, percent: Int, done: Long, total: Long) {
        Handler(Looper.getMainLooper()).post {
            channel.invokeMethod("progress", mapOf("id" to id, "percent" to percent, "done" to done, "total" to total))
        }
    }

    private fun openConn(url: String, task: DownloadTask): HttpURLConnection {
        val conn = URL(url).openConnection() as HttpURLConnection
        task.conn = conn
        conn.instanceFollowRedirects = true
        conn.connectTimeout = 15000
        conn.readTimeout = 30000
        conn.setRequestProperty("User-Agent", UA)
        conn.setRequestProperty("Accept", "*/*")
        val code = conn.responseCode
        if (code !in 200..299) {
            try { conn.errorStream?.close() } catch (_: Exception) {}
            conn.disconnect()
            throw Exception("HTTP $code")
        }
        return conn
    }

    private fun checkCancel(task: DownloadTask) {
        if (task.cancelled || Thread.currentThread().isInterrupted) throw CancelledException()
    }

    private fun copyStream(inp: java.io.InputStream, out: java.io.OutputStream, task: DownloadTask, total: Long, onBytes: (Long) -> Unit = {}) {
        val buf = ByteArray(64 * 1024)
        var read: Int
        var done = 0L
        var lastReport = System.currentTimeMillis()
        while (true) {
            checkCancel(task)
            read = inp.read(buf)
            if (read == -1) break
            out.write(buf, 0, read)
            done += read
            val now = System.currentTimeMillis()
            if (now - lastReport > 400) {
                lastReport = now
                val pct = if (total > 0) ((done * 100) / total).toInt().coerceIn(0, 99) else -1
                onBytes(done)
            }
        }
        onBytes(done)
    }

    private fun fetchText(url: String, task: DownloadTask): String {
        val conn = openConn(url, task)
        try {
            return conn.inputStream.bufferedReader(Charsets.UTF_8).readText()
        } finally {
            try { conn.disconnect() } catch (_: Exception) {}
        }
    }

    private fun downloadToFile(url: String, dest: File, task: DownloadTask) {
        val tmp = File(dest.parentFile, "${dest.name}.part")
        val conn = openConn(url, task)
        try {
            val total = conn.contentLengthLong
            BufferedInputStream(conn.inputStream).use { inp ->
                tmp.outputStream().use { out -> copyStream(inp, out, task, total) }
            }
            if (dest.exists()) dest.delete()
            tmp.renameTo(dest)
        } finally {
            try { conn.disconnect() } catch (_: Exception) {}
            if (tmp.exists()) tmp.delete()
        }
    }

    private fun extOf(uri: String, fallback: String): String {
        val path = uri.substringBefore('?')
        val dot = path.lastIndexOf('.')
        if (dot < 0) return fallback
        val ext = path.substring(dot + 1).lowercase()
        return if (ext.length in 2..5 && ext.all { it.isLetterOrDigit() }) ext else fallback
    }

    private fun resolveUri(base: String, relative: String): String =
        URL(URL(base), relative).toString()

    private fun replaceParam(line: String, key: String, newValue: String): String {
        val regex = Regex("$key=\"[^\"]*\"")
        return regex.replaceFirst(line, "$key=\"$newValue\"")
    }

    private fun downloadHls(initialUrl: String, firstPlaylist: String, outDir: File, task: DownloadTask): File {
        var baseUrl = initialUrl
        var text = firstPlaylist
        if (text.contains("#EXT-X-STREAM-INF")) {
            // Master playlist : choisit la variante de plus haut débit.
            var bestBandwidth = -1L
            var bestUri: String? = null
            val lines = text.lines()
            for (i in lines.indices) {
                if (lines[i].startsWith("#EXT-X-STREAM-INF")) {
                    val bwMatch = Regex("BANDWIDTH=(\\d+)").find(lines[i])
                    val bw = bwMatch?.groupValues?.get(1)?.toLongOrNull() ?: 0L
                    val next = (i + 1 until lines.size).firstOrNull { lines[it].trim().isNotEmpty() && !lines[it].startsWith("#") }?.let { lines[it].trim() }
                    if (next != null && bw >= bestBandwidth) {
                        bestBandwidth = bw
                        bestUri = next
                    }
                }
            }
            if (bestUri != null) {
                baseUrl = resolveUri(baseUrl, bestUri)
                text = fetchText(baseUrl, task)
            }
        }
        val mediaDir = outDir
        var segIndex = 0
        var keyIndex = 0
        val segLines = text.lines().map { it.trimEnd() }.filter { it.isNotEmpty() }
        val segmentCount = segLines.count { !it.startsWith("#") }
        val rewritten = StringBuilder("#EXTM3U\n")
        for (line in segLines) {
            checkCancel(task)
            if (line.startsWith("#EXT-X-MAP:") && line.contains("URI=\"")) {
                val origUri = Regex("URI=\"([^\"]+)\"").find(line)?.groupValues?.get(1)
                if (origUri != null) {
                    val name = "init_${keyIndex++}.${extOf(origUri, "mp4")}"
                    downloadToFile(resolveUri(baseUrl, origUri), File(mediaDir, name), task)
                    rewritten.appendLine(replaceParam(line, "URI", name))
                } else {
                    rewritten.appendLine(line)
                }
            } else if (line.startsWith("#EXT-X-KEY:") && line.contains("URI=\"") && !line.contains("METHOD=NONE")) {
                val origUri = Regex("URI=\"([^\"]+)\"").find(line)?.groupValues?.get(1)
                if (origUri != null) {
                    val name = "key_${keyIndex++}.bin"
                    downloadToFile(resolveUri(baseUrl, origUri), File(mediaDir, name), task)
                    rewritten.appendLine(replaceParam(line, "URI", name))
                } else {
                    rewritten.appendLine(line)
                }
            } else if (line.startsWith("#")) {
                rewritten.appendLine(line)
            } else {
                val name = "seg_$segIndex.${extOf(line, "ts")}"
                downloadToFile(resolveUri(baseUrl, line), File(mediaDir, name), task)
                segIndex++
                val pct = if (segmentCount > 0) (segIndex * 95 / segmentCount) else 0
                postProgress(taskId(task), pct, segIndex.toLong(), segmentCount.toLong())
                rewritten.appendLine(name)
            }
        }
        postProgress(taskId(task), 100, segmentCount.toLong(), segmentCount.toLong())
        val playlistFile = File(mediaDir, "playlist.m3u8")
        playlistFile.writeText(rewritten.toString(), Charsets.UTF_8)
        return playlistFile
    }

    private val taskIds = ConcurrentHashMap<DownloadTask, String>()
    private fun taskId(task: DownloadTask): String = taskIds[task] ?: ""

    private fun dirSize(dir: File): Long = dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }

    private fun runDownload(id: String, url: String, outDir: File, task: DownloadTask): Map<String, Any> {
        taskIds[task] = id
        try {
            if (outDir.exists()) outDir.deleteRecursively()
            outDir.mkdirs()
            val conn = openConn(url, task)
            val tmpFile = File(outDir, "download.part")
            var hlsResult: File? = null
            try {
                val contentType = conn.contentType?.lowercase() ?: ""
                val bis = BufferedInputStream(conn.inputStream)
                bis.mark(16)
                val head = ByteArray(8)
                val n = bis.read(head)
                bis.reset()
                val isM3u8 = contentType.contains("mpegurl") || (n >= 7 && String(head, 0, n, Charsets.UTF_8).startsWith("#EXTM3U"))
                if (isM3u8) {
                    val playlistText = bis.bufferedReader(Charsets.UTF_8).readText()
                    conn.disconnect()
                    val playlist = downloadHls(url, playlistText, outDir, task)
                    hlsResult = playlist
                } else {
                    val total = conn.contentLengthLong
                    tmpFile.outputStream().use { out ->
                        copyStream(bis, out, task, total) { done ->
                            val pct = if (total > 0) ((done * 98) / total).toInt().coerceIn(0, 98) else -1
                            postProgress(id, pct, done, total)
                        }
                    }
                    postProgress(id, 100, tmpFile.length(), tmpFile.length())
                }
            } finally {
                try { conn.disconnect() } catch (_: Exception) {}
            }
            checkCancel(task)
            val finalFile = hlsResult ?: File(outDir, "video.${extOf(url, "mp4")}").also {
                if (tmpFile.exists() && !tmpFile.renameTo(it)) {
                    tmpFile.copyTo(it, overwrite = true)
                    tmpFile.delete()
                }
            }
            val size = dirSize(outDir)
            return mapOf("ok" to true, "path" to finalFile.absolutePath, "size" to size)
        } catch (e: CancelledException) {
            outDir.deleteRecursively()
            throw e
        } catch (e: Exception) {
            outDir.deleteRecursively()
            if (task.cancelled) throw CancelledException()
            throw e
        } finally {
            taskIds.remove(task)
        }
    }
}
