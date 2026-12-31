package ru.grustnogramneo.grustnogram_neo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

// Общие данные для системных уведомлений: каналы, настройки, список
// увиденных сообщений и отмена уведомлений. Настройки лежат в приватных
// SharedPreferences приложения и переживают перезапуск процесса.
object NeoNotify {
    const val PREFS = "neo_notify"
    const val CHANNEL_SERVICE = "neo_service"
    // Версия в id канала нужна, чтобы звук и вибрация применились и у тех,
    // у кого старые каналы уже были созданы (настройки канала в Android
    // после создания приложением не меняются). v3 создаётся заново, а
    // neo_messages и neo_messages_v2 удаляются.
    const val CHANNEL_MESSAGES = "neo_messages_v3"
    val LEGACY_CHANNEL_MESSAGES = listOf("neo_messages", "neo_messages_v2")
    const val SERVICE_NOTICE_ID = 7001
    const val POLL_INTERVAL_MS = 10_000L
    const val CHAT_NOTICE_BASE = 10000

    /// Приложение сейчас на переднем плане (опрос и всплывающие уведомления
    /// делает Dart). Хранится в памяти процесса, чтобы после перезагрузки
    /// или перезапуска службы не осталось устаревшего «видимо».
    @Volatile
    var appVisible: Boolean = false

    fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun createChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_SERVICE) == null) {
            val channel = NotificationChannel(
                CHANNEL_SERVICE,
                "Фоновые уведомления",
                NotificationManager.IMPORTANCE_LOW
            )
            channel.description = "Незаметное уведомление о том, что Neo следит за новыми сообщениями"
            channel.setShowBadge(false)
            channel.enableLights(false)
            channel.enableVibration(false)
            channel.setSound(null, null)
            nm.createNotificationChannel(channel)
        }
        // Старые каналы могли остаться без звука — убираем их, вместо них
        // будет создан CHANNEL_MESSAGES с явным звуком и вибрацией.
        for (legacy in LEGACY_CHANNEL_MESSAGES) {
            try {
                if (nm.getNotificationChannel(legacy) != null) {
                    nm.deleteNotificationChannel(legacy)
                }
            } catch (_: Exception) {
            }
        }
        if (nm.getNotificationChannel(CHANNEL_MESSAGES) == null) {
            val channel = NotificationChannel(
                CHANNEL_MESSAGES,
                "Сообщения",
                NotificationManager.IMPORTANCE_HIGH
            )
            channel.description = "Уведомления о новых сообщениях в беседах"
            channel.enableVibration(true)
            channel.vibrationPattern = longArrayOf(0, 300, 150, 300)
            channel.enableLights(true)
            channel.lightColor = Color.parseColor("#4C8DFF")
            channel.setShowBadge(true)
            val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            if (sound != null) {
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                channel.setSound(sound, attrs)
            }
            nm.createNotificationChannel(channel)
        }
    }

    /// Разрешено ли приложению показывать уведомления (и разрешение Android
    /// 13+, и системный переключатель уведомлений приложения).
    fun notificationsAllowed(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                return false
            }
        }
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return try {
            nm.areNotificationsEnabled()
        } catch (_: Exception) {
            true
        }
    }

    /// Короткий звук нового сообщения, когда приложение открыто (системное
    /// уведомление в этот момент не показывается, а верхнее всплывающее
    /// уведомление само по себе звука не издаёт).
    fun playNotificationSound(context: Context) {
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION) ?: return
            val ringtone = RingtoneManager.getRingtone(context.applicationContext, uri) ?: return
            ringtone.audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            ringtone.play()
        } catch (_: Exception) {
        }
    }

    fun configure(
        context: Context,
        token: String,
        userId: String,
        nickname: String,
        enabled: Boolean,
        muted: List<String>
    ) {
        createChannels(context)
        prefs(context).edit()
            .putString("token", token)
            .putString("user_id", userId)
            .putString("nickname", nickname)
            .putBoolean("enabled", enabled)
            .putStringSet("muted", muted.toSet())
            .apply()
        if (!enabled || token.isEmpty()) {
            NeoNotifyService.stop(context)
            cancelAll(context)
        } else {
            // Для бесед, у которых только что отключили уведомления,
            // убираем уже показанные системные уведомления.
            for (chatId in muted) cancelChat(context, chatId)
            // Служба теперь работает и на переднем плане (опрос в это время
            // не идёт), чтобы Android не запретил её запуск из фона. Пока
            // приложение открыто, она просто ждёт; при уходе в фон сразу
            // начинает опрос.
            NeoNotify.appVisible = true
            NeoNotifyService.start(context)
        }
    }

    // Дополняет карту увиденных сообщений (id беседы -> id сообщения).
    fun setSeen(context: Context, ids: Map<String, String>) {
        if (ids.isEmpty()) return
        val prefs = prefs(context)
        val current = parseSeen(prefs.getString("seen", "{}"))
        var changed = false
        for ((chatId, msgId) in ids) {
            if (chatId.isEmpty() || msgId.isEmpty()) continue
            if (current.optString(chatId, "") != msgId) {
                current.put(chatId, msgId)
                changed = true
            }
        }
        if (changed || !prefs.getBoolean("seen_initialized", false)) {
            prefs.edit()
                .putString("seen", current.toString())
                .putBoolean("seen_initialized", true)
                .apply()
        }
    }

    fun getSeen(context: Context): Map<String, String> {
        val obj = parseSeen(prefs(context).getString("seen", "{}"))
        val out = LinkedHashMap<String, String>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            val value = obj.optString(key, "")
            if (key.isNotEmpty() && value.isNotEmpty()) out[key] = value
        }
        return out
    }

    fun parseSeen(raw: String?): JSONObject {
        if (raw.isNullOrEmpty()) return JSONObject()
        return try {
            JSONObject(raw)
        } catch (_: Exception) {
            JSONObject()
        }
    }

    fun chatNoticeId(chatId: String): Int =
        CHAT_NOTICE_BASE + (chatId.hashCode() and 0x0FFF)

    fun cancelChat(context: Context, chatId: String) {
        if (chatId.isEmpty() || chatId == "0") return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            nm.cancel(chatNoticeId(chatId))
        } catch (_: Exception) {
        }
    }

    fun cancelAll(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            nm.cancelAll()
        } catch (_: Exception) {
        }
    }

    // Выход из аккаунта: забываем токен и увиденные сообщения, глушим фон.
    fun clear(context: Context) {
        prefs(context).edit().clear().apply()
        NeoNotifyService.stop(context)
        cancelAll(context)
    }
}

// Фоновая служба системных уведомлений. Запускается, пока приложение ещё
// на переднем плане (из NeoNotify.configure), и, как только приложение
// ушло в фон (NeoNotify.appVisible = false), раз в 10 секунд проверяет
// `/dialogs`: о новых сообщениях (кроме своих и бесед с отключёнными
// уведомлениями) показывает системное уведомление. Нажатие на уведомление
// открывает нужный чат.
class NeoNotifyService : Service() {
    @Volatile
    private var running = false
    private var thread: Thread? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        NeoNotify.createChannels(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val prefs = NeoNotify.prefs(this)
        val token = prefs.getString("token", "").orEmpty()
        if (!prefs.getBoolean("enabled", true) ||
            token.isEmpty() ||
            !NeoNotify.notificationsAllowed(this)
        ) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            val notification = buildServiceNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NeoNotify.SERVICE_NOTICE_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                )
            } else {
                startForeground(NeoNotify.SERVICE_NOTICE_ID, notification)
            }
        } catch (_: Exception) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (!running) {
            running = true
            thread = Thread({ pollLoop() }, "neo-notify-poll").also { it.start() }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        thread?.interrupt()
        thread = null
        releaseWakeLock()
        super.onDestroy()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "GrustnogramNeo:notify"
            ).apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
        wakeLock = null
    }

    private fun pollLoop() {
        while (running) {
            // Пока приложение открыто, опросом и всплывающими уведомлениями
            // занимается Dart. Ждём здесь и сразу начинаем опрос, как только
            // приложение ушло в фон. Wake lock нужен только в фоне, чтобы
            // не расходовать батарею, пока приложение открыто.
            if (NeoNotify.appVisible) {
                releaseWakeLock()
                try {
                    Thread.sleep(500L)
                } catch (_: InterruptedException) {
                    return
                }
                continue
            }
            acquireWakeLock()
            try {
                pollOnce()
            } catch (_: Exception) {
            }
            if (!running) break
            var waited = 0L
            while (running && waited < NeoNotify.POLL_INTERVAL_MS && !NeoNotify.appVisible) {
                try {
                    Thread.sleep(500L)
                } catch (_: InterruptedException) {
                    return
                }
                waited += 500L
            }
        }
    }

    private fun pollOnce() {
        if (NeoNotify.appVisible) return
        val prefs = NeoNotify.prefs(this)
        val token = prefs.getString("token", "").orEmpty()
        if (!prefs.getBoolean("enabled", true) || token.isEmpty() ||
            !NeoNotify.notificationsAllowed(this)
        ) {
            stopSelf()
            return
        }

        val body = fetchDialogs(token) ?: return
        val root = try {
            JSONObject(body)
        } catch (_: Exception) {
            return
        }
        val errors = root.optJSONArray("err")
        if (errors != null) {
            for (i in 0 until errors.length()) {
                if (errors.optInt(i, 0) != 0) return
            }
        }
        val dialogs = root.optJSONArray("data") ?: return

        val nick = prefs.getString("nickname", "").orEmpty()
        val muted = prefs.getStringSet("muted", emptySet()) ?: emptySet()
        val initialized = prefs.getBoolean("seen_initialized", false)
        // Читаем карту увиденного после сетевого запроса, чтобы не
        // потерять обновления, пришедшие из приложения во время опроса.
        val seen = NeoNotify.parseSeen(prefs.getString("seen", "{}"))
        var changed = false

        for (i in 0 until dialogs.length()) {
            val dialog = dialogs.optJSONObject(i) ?: continue
            val circleId = dialog.opt("id")?.toString().orEmpty()
            if (circleId.isEmpty() || circleId == "0") continue
            val last = dialog.optJSONObject("last_message") ?: continue
            val msgId = last.opt("id")?.toString().orEmpty()
            if (msgId.isEmpty() || msgId == "0") continue
            val previous = if (seen.has(circleId)) seen.optString(circleId, "") else ""
            if (previous == msgId) continue
            seen.put(circleId, msgId)
            changed = true
            if (!initialized) continue

            val user = last.optJSONObject("user")
            // В last_message может быть пустая строка nickname — тогда
            // берём ник из вложенного user, а не считаем поле отсутствующим.
            val msgNick = firstNonEmpty(
                last.optString("nickname", ""),
                user?.optString("nickname", "") ?: ""
            )
            val mine = nick.isNotEmpty() && msgNick.equals(nick, ignoreCase = true)
            if (mine || muted.contains(circleId)) continue
            showMessageNotification(dialog, last, circleId, msgId)
        }

        // Если опрос прошёл успешно, базовая линия запомнена даже при
        // пустом списке бесед — иначе самое первое новое сообщение
        // в новом аккаунте было бы принято за начальную загрузку.
        if (changed || !initialized) {
            prefs.edit()
                .putString("seen", seen.toString())
                .putBoolean("seen_initialized", true)
                .apply()
        }
    }

    private fun fetchDialogs(token: String): String? {
        var conn: HttpURLConnection? = null
        try {
            val url = URL("https://msg.grustnogram.ru/dialogs?type=0&limit=30")
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 10000
                readTimeout = 10000
                setRequestProperty("Accept", "application/json")
                setRequestProperty("User-Agent", "GrustnogramNeo/0.14")
                setRequestProperty("Access-Token", token)
            }
            val code = conn.responseCode
            if (code < 200 || code >= 300) return null
            return conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } catch (_: Exception) {
            return null
        } finally {
            try {
                conn?.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    private fun firstNonEmpty(vararg values: String?): String {
        for (value in values) {
            if (!value.isNullOrBlank()) return value
        }
        return ""
    }

    private fun showMessageNotification(
        dialog: JSONObject,
        last: JSONObject,
        circleId: String,
        msgId: String
    ) {
        val user = last.optJSONObject("user")
        val nick = firstNonEmpty(
            last.optString("nickname", ""),
            user?.optString("nickname", "") ?: "",
            dialog.optString("nickname", "")
        )
        val name = firstNonEmpty(
            last.optString("name", ""),
            user?.optString("name", "") ?: ""
        )
        val dialogTitle = dialog.optString("title", "")
        val personal = dialog.optInt("personal", 0) == 1 || last.optInt("personal", 0) == 1
        val fallbackTitle = when {
            dialogTitle.isNotEmpty() -> dialogTitle
            nick.isNotEmpty() -> "@$nick"
            else -> "Новое сообщение"
        }
        val who = when {
            nick.isNotEmpty() && name.isNotEmpty() -> "$name (@$nick)"
            nick.isNotEmpty() -> "@$nick"
            name.isNotEmpty() -> name
            else -> fallbackTitle
        }
        var message = last.optString("message", "").replace(Regex("\\s+"), " ").trim()
        if (message.isEmpty()) {
            val attachments = last.optJSONArray("attachments")
            message = if (attachments != null && attachments.length() > 0) {
                "Вложение"
            } else {
                "Новое сообщение"
            }
        }
        val avatar = dialog.optString(
            "avatar_100",
            dialog.optString("avatar", "")
        )
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("neo_chat_id", circleId)
            putExtra("neo_chat_title", fallbackTitle)
            putExtra("neo_nick", nick)
            putExtra("neo_name", name)
            putExtra("neo_avatar", avatar)
            putExtra("neo_personal", if (personal) 1 else 0)
            putExtra("neo_dialog_title", dialogTitle)
            putExtra("neo_msg_id", msgId)
        }
        val pending = PendingIntent.getActivity(
            this,
            circleId.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = NotificationCompat.Builder(this, NeoNotify.CHANNEL_MESSAGES)
            .setSmallIcon(R.drawable.ic_stat_neo)
            .setColor(Color.parseColor("#4C8DFF"))
            .setContentTitle(who)
            .setContentText(message)
            .setStyle(NotificationCompat.BigTextStyle().bigText(message))
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setVibrate(longArrayOf(0, 300, 150, 300))
            .setLights(Color.parseColor("#4C8DFF"), 500, 1500)
            .setContentIntent(pending)
        // На Android 8+ звук берётся из канала, но на старых версиях
        // явно задаём его и в самом уведомлении.
        val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        if (sound != null) builder.setSound(sound)
        val notification = builder.build()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            nm.notify(NeoNotify.chatNoticeId(circleId), notification)
        } catch (_: SecurityException) {
        }
    }

    private fun buildServiceNotification(): Notification {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pending = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, NeoNotify.CHANNEL_SERVICE)
            .setSmallIcon(R.drawable.ic_stat_neo)
            .setContentTitle("Grustnogram Neo")
            .setContentText("Следим за новыми сообщениями")
            .setContentIntent(pending)
            .setOngoing(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
    }

    companion object {
        fun start(context: Context) {
            val prefs = NeoNotify.prefs(context)
            if (!prefs.getBoolean("enabled", true)) return
            if (prefs.getString("token", "").orEmpty().isEmpty()) return
            if (!NeoNotify.notificationsAllowed(context)) return
            try {
                val intent = Intent(context, NeoNotifyService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
            }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, NeoNotifyService::class.java))
            } catch (_: Exception) {
            }
        }
    }
}

// После перезагрузки телефона снова запускает фоновую службу, если
// пользователь вошёл в аккаунт и уведомления включены.
class NeoNotifyBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            NeoNotify.createChannels(context)
            NeoNotifyService.start(context)
        }
    }
}
