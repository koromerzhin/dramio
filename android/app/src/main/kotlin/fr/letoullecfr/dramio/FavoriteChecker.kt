package fr.letoullecfr.dramio

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Build
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

object FavoriteChecker {
    private const val UA = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"

    fun check(dbPath: String): List<Map<String, Any>> {
        if (!File(dbPath).exists()) return emptyList()
        val results = mutableListOf<Map<String, Any>>()
        val db = SQLiteDatabase.openDatabase(dbPath, null, SQLiteDatabase.OPEN_READWRITE)
        db.use {
            db.execSQL("PRAGMA busy_timeout = 5000")
            val cols = mutableSetOf<String>()
            db.rawQuery("PRAGMA table_info(stories)", null).use { c ->
                val idx = c.getColumnIndex("name")
                while (c.moveToNext()) cols.add(c.getString(idx))
            }
            if (!cols.contains("has_new_episode")) {
                db.execSQL("ALTER TABLE stories ADD COLUMN has_new_episode INTEGER NOT NULL DEFAULT 0")
            }

            val favorites = mutableListOf<Triple<String, String, Int?>>()
            db.rawQuery("SELECT url, title, episode_count FROM stories WHERE is_favorite = 1", null).use { c ->
                while (c.moveToNext()) {
                    val count = if (c.isNull(2)) null else c.getInt(2)
                    favorites.add(Triple(c.getString(0), c.getString(1), count))
                }
            }

            for ((url, title, storedCount) in favorites) {
                val slug = Uri.parse(url).lastPathSegment ?: continue
                var conn: HttpURLConnection? = null
                try {
                    val apiUrl = "https://nartodrama.com/e/rs/detail/watch/$slug/check-new-episodes?lang=fr-FR"
                    conn = URL(apiUrl).openConnection() as HttpURLConnection
                    conn.requestMethod = "GET"
                    conn.connectTimeout = 12000
                    conn.readTimeout = 15000
                    conn.setRequestProperty("Accept", "application/json")
                    conn.setRequestProperty("User-Agent", UA)
                    if (conn.responseCode == 200) {
                        val text = conn.inputStream.bufferedReader().use { it.readText() }
                        val json = JSONObject(text)
                        val current = json.optInt("current_count", json.optInt("new_count", 0))
                        if (current > 0) {
                            if (storedCount == null) {
                                val v = ContentValues().apply { put("episode_count", current) }
                                db.update("stories", v, "url = ?", arrayOf(url))
                            } else if (current > storedCount) {
                                val v = ContentValues().apply {
                                    put("episode_count", current)
                                    put("has_new_episode", 1)
                                }
                                db.update("stories", v, "url = ?", arrayOf(url))
                                results.add(mapOf("url" to url, "title" to title, "count" to current, "added" to (current - storedCount)))
                            }
                        }
                    }
                } catch (_: Exception) {
                    // Une histoire en erreur ne bloque pas les autres.
                } finally {
                    conn?.disconnect()
                }
            }
        }
        return results
    }
}

fun postNotification(context: Context, title: String, body: String, storyUrl: String? = null) {
    val channelId = "dramio_updates"
    val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        nm.createNotificationChannel(NotificationChannel(channelId, "Épisodes et favoris", NotificationManager.IMPORTANCE_DEFAULT))
    }
    val intent = Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        if (storyUrl != null) putExtra("story_url", storyUrl)
    }
    val pi = PendingIntent.getActivity(
        context, 0, intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(context, channelId) else Notification.Builder(context)
    val notif = builder
        .setSmallIcon(R.mipmap.ic_launcher)
        .setContentTitle(title)
        .setContentText(body)
        .setStyle(Notification.BigTextStyle().bigText(body))
        .setAutoCancel(true)
        .setContentIntent(pi)
        .build()
    val id = storyUrl?.hashCode() ?: ((System.currentTimeMillis() and 0x7fffffff).toInt())
    nm.notify(id, notif)
}

fun postNewEpisodesNotification(context: Context, items: List<Map<String, Any>>) {
    if (items.isEmpty()) return
    if (items.size == 1) {
        val item = items.first()
        postNotification(
            context,
            "Nouvel épisode : ${item["title"]}",
            "${item["count"]} épisodes disponibles (+${item["added"]}).",
            item["url"] as String
        )
    } else {
        val names = items.take(3).joinToString(", ") { it["title"] as String }
        val more = if (items.size > 3) " (+${items.size - 3} autres)" else ""
        postNotification(context, "Nouveaux épisodes dans vos favoris", "$names$more")
    }
}

class FavoriteCheckWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    override fun doWork(): Result {
        val prefs = applicationContext.getSharedPreferences("dramio_bg", Context.MODE_PRIVATE)
        if (!prefs.getBoolean("enabled", true)) return Result.success()
        val dbPath = prefs.getString("dbPath", null) ?: return Result.success()
        return try {
            val found = FavoriteChecker.check(dbPath)
            if (found.isNotEmpty()) postNewEpisodesNotification(applicationContext, found)
            Result.success()
        } catch (_: Exception) {
            Result.retry()
        }
    }
}
