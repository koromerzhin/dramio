package fr.letoullecfr.dramio

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.sqlite.SQLiteDatabase
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val requestExportCode = 4201
    private val requestImportCode = 4202
    private var pendingDbActionResult: MethodChannel.Result? = null
    private var dbPathForAction: String = ""
    private var pendingDeepLink: String? = null
    private var linkChannel: MethodChannel? = null

    private fun linkCandidate(source: Intent?): String? {
        if (source == null) return null
        val raw = if (source.action == Intent.ACTION_SEND) {
            source.getStringExtra(Intent.EXTRA_TEXT)
        } else {
            source.dataString
        } ?: return null
        val lower = raw.lowercase()
        return if (lower.contains("dramio:") ||
            lower.contains("nartodrama.com/detail/watch/") ||
            lower.contains("koromerzhin.github.io/dramio/")
        ) raw else null
    }

    private fun handleLinkIntent(source: Intent?) {
        val data = linkCandidate(source) ?: return
        val ch = linkChannel
        if (ch != null) {
            ch.invokeMethod("onLink", data)
        } else {
            pendingDeepLink = data
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleLinkIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        OfflineDownloader.register(flutterEngine.dartExecutor.binaryMessenger)
        val lc = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dramio/links")
        linkChannel = lc
        lc.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> {
                    result.success(pendingDeepLink)
                    pendingDeepLink = null
                }
                "shareText" -> {
                    val text = call.argument<String>("text") ?: ""
                    val subject = call.argument<String>("subject") ?: "Dramio"
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_SUBJECT, subject)
                        putExtra(Intent.EXTRA_TEXT, text)
                    }
                    startActivity(Intent.createChooser(send, subject))
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        val initialData = linkCandidate(intent)
        if (initialData != null) {
            pendingDeepLink = initialData
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dramio/notifications").setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> {
                    if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1001)
                    }
                    result.success(true)
                }
                "getAppInfo" -> {
                    try {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                        result.success(mapOf("versionName" to (info.versionName ?: "1.0.0"), "versionCode" to code.toString()))
                    } catch (e: Exception) {
                        result.success(mapOf("versionName" to "1.0.0", "versionCode" to ""))
                    }
                }
                "openUrl" -> {
                    try {
                        val target = call.argument<String>("url") ?: ""
                        startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(target)))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_URL_FAILED", e.message, null)
                    }
                }
                "exportDatabase" -> {
                    val dbPath = call.argument<String>("dbPath") ?: ""
                    if (pendingDbActionResult != null) { result.error("busy", "Action en cours", null); return@setMethodCallHandler }
                    // Checkpoint WAL vers le fichier principal pour un export cohérent.
                    try {
                        if (File(dbPath).exists()) {
                            val db = SQLiteDatabase.openDatabase(dbPath, null, SQLiteDatabase.OPEN_READWRITE)
                            db.rawQuery("PRAGMA wal_checkpoint(TRUNCATE)", null).close()
                            db.close()
                        }
                    } catch (_: Exception) {}
                    dbPathForAction = dbPath
                    pendingDbActionResult = result
                    val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, "dramio-backup-$stamp.db")
                    }
                    startActivityForResult(intent, requestExportCode)
                }
                "importDatabase" -> {
                    val dbPath = call.argument<String>("dbPath") ?: ""
                    if (pendingDbActionResult != null) { result.error("busy", "Action en cours", null); return@setMethodCallHandler }
                    dbPathForAction = dbPath
                    pendingDbActionResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                    }
                    startActivityForResult(intent, requestImportCode)
                }
                "showNotification" -> {
                    val title = call.argument<String>("title") ?: ""
                    val body = call.argument<String>("body") ?: ""
                    postNotification(this, title, body)
                    result.success(true)
                }
                "setBackgroundCheck" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val minutes = (call.argument<Int>("minutes") ?: 60).coerceAtLeast(15)
                    val dbPath = call.argument<String>("dbPath")
                    val prefs = getSharedPreferences("dramio_bg", Context.MODE_PRIVATE)
                    prefs.edit().putBoolean("enabled", enabled).apply {
                        if (dbPath != null) putString("dbPath", dbPath)
                    }.apply()
                    val wm = WorkManager.getInstance(this)
                    if (enabled) {
                        val constraints = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()
                        val req = PeriodicWorkRequestBuilder<FavoriteCheckWorker>(minutes.toLong(), TimeUnit.MINUTES)
                            .setConstraints(constraints)
                            .build()
                        wm.enqueueUniquePeriodicWork("dramio_fav_check", ExistingPeriodicWorkPolicy.UPDATE, req)
                    } else {
                        wm.cancelUniqueWork("dramio_fav_check")
                    }
                    result.success(true)
                }
                "runCheckNow" -> {
                    val dbPath = call.argument<String>("dbPath") ?: ""
                    thread {
                        val handler = Handler(Looper.getMainLooper())
                        try {
                            val found = FavoriteChecker.check(dbPath)
                            handler.post { result.success(found) }
                        } catch (e: Exception) {
                            handler.post { result.error("check_failed", e.message, null) }
                        }
                    }
                }
                "httpGet" -> {
                    val target = call.argument<String>("url") ?: ""
                    val ajax = call.argument<Boolean>("ajax") ?: false
                    val cookie = call.argument<String>("cookie") ?: ""
                    thread {
                        var conn: java.net.HttpURLConnection? = null
                        var body: String? = null
                        try {
                            val connection = java.net.URL(target).openConnection() as java.net.HttpURLConnection
                            conn = connection
                            connection.instanceFollowRedirects = true
                            connection.connectTimeout = 15000
                            connection.readTimeout = 20000
                            connection.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36")
                            connection.setRequestProperty("Accept", if (ajax) "application/json" else "text/html,application/xhtml+xml")
                            if (ajax) connection.setRequestProperty("X-Requested-With", "XMLHttpRequest")
                            if (cookie.isNotEmpty()) connection.setRequestProperty("Cookie", cookie)
                            if (connection.responseCode in 200..299) {
                                body = connection.inputStream.bufferedReader(Charsets.UTF_8).readText()
                            } else {
                                connection.errorStream?.close()
                            }
                        } catch (_: Exception) {
                            body = null
                        } finally {
                            try { conn?.disconnect() } catch (_: Exception) {}
                        }
                        Handler(Looper.getMainLooper()).post { result.success(body) }
                    }
                }
                "resolveUrl" -> {
                    val target = call.argument<String>("url") ?: ""
                    thread {
                        var conn: java.net.HttpURLConnection? = null
                        var finalUrl = target
                        try {
                            val connection = java.net.URL(target).openConnection() as java.net.HttpURLConnection
                            conn = connection
                            connection.instanceFollowRedirects = true
                            connection.connectTimeout = 15000
                            connection.readTimeout = 15000
                            connection.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36")
                            connection.responseCode
                            finalUrl = connection.url.toString()
                            connection.disconnect()
                        } catch (_: Exception) {
                            try { conn?.disconnect() } catch (_: Exception) {}
                        }
                        Handler(Looper.getMainLooper()).post { result.success(finalUrl) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == requestExportCode || requestCode == requestImportCode) {
            val pending = pendingDbActionResult
            pendingDbActionResult = null
            if (pending == null) { super.onActivityResult(requestCode, resultCode, data); return }
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                pending.success(mapOf("ok" to false, "cancelled" to true))
                return
            }
            val targetPath = dbPathForAction
            thread {
                val handler = Handler(Looper.getMainLooper())
                try {
                    if (requestCode == requestExportCode) {
                        contentResolver.openOutputStream(uri, "wt")!!.use { out ->
                            File(targetPath).inputStream().use { inp -> inp.copyTo(out) }
                        }
                        handler.post { pending.success(mapOf("ok" to true, "cancelled" to false)) }
                    } else {
                        val tmp = File(cacheDir, "import_check.db")
                        contentResolver.openInputStream(uri)!!.use { inp ->
                            tmp.outputStream().use { out -> inp.copyTo(out) }
                        }
                        val checkDb = SQLiteDatabase.openDatabase(tmp.absolutePath, null, SQLiteDatabase.OPEN_READONLY)
                        val c = checkDb.rawQuery("SELECT count(*) FROM stories", null)
                        c.moveToFirst()
                        c.close()
                        checkDb.close()
                        // Fermer proprement la base courante côté Flutter est déjà fait ; on copie le fichier.
                        File("$targetPath-wal").delete()
                        File("$targetPath-shm").delete()
                        tmp.copyTo(File(targetPath), overwrite = true)
                        tmp.delete()
                        handler.post { pending.success(mapOf("ok" to true, "cancelled" to false)) }
                    }
                } catch (e: Exception) {
                    handler.post { pending.error("db_backup_failed", e.message ?: "Erreur sauvegarde", null) }
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
