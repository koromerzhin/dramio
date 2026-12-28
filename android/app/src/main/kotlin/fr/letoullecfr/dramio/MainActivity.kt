package fr.letoullecfr.dramio

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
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
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dramio/notifications").setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> {
                    if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1001)
                    }
                    result.success(true)
                }
                "showNotification" -> {
                    val title = call.argument<String>("title") ?: ""
                    val body = call.argument<String>("body") ?: ""
                    postNotification(this, title, body)
                    result.success(true)
                }
                "setBackgroundCheck" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val dbPath = call.argument<String>("dbPath")
                    val prefs = getSharedPreferences("dramio_bg", Context.MODE_PRIVATE)
                    prefs.edit().putBoolean("enabled", enabled).apply {
                        if (dbPath != null) putString("dbPath", dbPath)
                    }.apply()
                    val wm = WorkManager.getInstance(this)
                    if (enabled) {
                        val constraints = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()
                        val req = PeriodicWorkRequestBuilder<FavoriteCheckWorker>(60, TimeUnit.MINUTES)
                            .setConstraints(constraints)
                            .build()
                        wm.enqueueUniquePeriodicWork("dramio_fav_check", ExistingPeriodicWorkPolicy.KEEP, req)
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
}
