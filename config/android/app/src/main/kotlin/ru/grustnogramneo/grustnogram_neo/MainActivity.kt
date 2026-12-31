package ru.grustnogramneo.grustnogram_neo

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingNotificationTap: Map<String, Any?>? = null

    companion object {
        private const val CHANNEL = "neo/updates"
        private const val SAVE_CHANNEL = "neo/save"
        private const val NOTIFY_CHANNEL = "neo/notify"
        private const val REQ_POST_NOTIFICATIONS = 7801
        private const val AUTHORITY_SUFFIX = ".neo.updates"

        // SHA-256 сертификата релизного ключа подписи (0.14.0+). Ключ хранится
        // только в секретах GitHub Actions; APK с другой подписью не ставим.
        private const val PINNED_CERT_SHA256 =
            "53cb2942f44fb4e35a016597e1ad9c2f077f9559abe124740f5cf30586586148"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getUpdateDir" -> result.success(updateDir().absolutePath)
                    "installApk" -> installApk(call, result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SAVE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveMedia" -> saveMedia(call, result)
                    else -> result.notImplemented()
                }
            }
        NeoNotify.createChannels(this)
        extractNotificationTap(intent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "configure" -> {
                        val muted = call.argument<List<String>>("muted") ?: emptyList()
                        NeoNotify.configure(
                            this,
                            call.argument<String>("token") ?: "",
                            call.argument<String>("userId") ?: "",
                            call.argument<String>("nickname") ?: "",
                            call.argument<Boolean>("enabled") ?: true,
                            muted
                        )
                        result.success(true)
                    }
                    "setSeen" -> {
                        val seen = call.argument<Map<String, String>>("seen") ?: emptyMap()
                        NeoNotify.setSeen(this, seen)
                        result.success(true)
                    }
                    "getSeen" -> result.success(NeoNotify.getSeen(this))
                    "consumePendingTap" -> {
                        val tap = pendingNotificationTap
                        pendingNotificationTap = null
                        result.success(tap)
                    }
                    "cancelNotification" -> {
                        NeoNotify.cancelChat(this, call.argument<String>("chatId") ?: "")
                        result.success(true)
                    }
                    "clear" -> {
                        NeoNotify.clear(this)
                        result.success(true)
                    }
                    "requestPermission" -> requestNotificationPermission(result)
                    "playSound" -> {
                        NeoNotify.playNotificationSound(this)
                        result.success(true)
                    }
                    "openNotificationSettings" -> {
                        try {
                            val settings = Intent(
                                Settings.ACTION_APP_NOTIFICATION_SETTINGS
                            ).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(settings)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// Запоминает данные чата из нажатого системного уведомления. Dart
    /// забирает их при возобновлении приложения (или при запуске).
    private fun extractNotificationTap(intent: Intent?) {
        val chatId = intent?.getStringExtra("neo_chat_id") ?: return
        if (chatId.isEmpty()) return
        pendingNotificationTap = mapOf(
            "circleId" to chatId,
            "title" to (intent.getStringExtra("neo_chat_title") ?: ""),
            "nick" to (intent.getStringExtra("neo_nick") ?: ""),
            "name" to (intent.getStringExtra("neo_name") ?: ""),
            "avatar" to (intent.getStringExtra("neo_avatar") ?: ""),
            "personal" to (intent.getIntExtra("neo_personal", 0) == 1),
            "dialogTitle" to (intent.getStringExtra("neo_dialog_title") ?: "")
        )
        intent.removeExtra("neo_chat_id")
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractNotificationTap(intent)
    }

    override fun onPause() {
        super.onPause()
        // Активность уходит в фон: разрешаем фоновой службе опрос и
        // запускаем её, если она ещё не работает.
        NeoNotify.appVisible = false
        NeoNotifyService.start(this)
    }

    override fun onStop() {
        super.onStop()
        // Экран мог погаснуть или активность скрылась без onPause на
        // некоторых прошивках — в любом случае опрос должен идти в службе.
        NeoNotify.appVisible = false
        NeoNotifyService.start(this)
    }

    override fun onResume() {
        super.onResume()
        // Приложение снова открыто: опрос и всплывающие уведомления делает
        // Dart, а фоновая служба (если уже запущена) просто ждёт в фоне.
        // Не останавливаем её, чтобы Android не запретил повторный запуск
        // foreground-службы при следующем уходе в фон.
        NeoNotify.appVisible = true
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(NeoNotify.notificationsAllowed(this))
            return
        }
        if (NeoNotify.notificationsAllowed(this)) {
            result.success(true)
            return
        }
        // Повторный запрос, пока открыт системный диалог: запоминаем
        // последний колбэк, ответ придёт в onRequestPermissionsResult.
        pendingPermissionResult = result
        try {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_POST_NOTIFICATIONS
            )
        } catch (e: Exception) {
            pendingPermissionResult = null
            result.success(false)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_POST_NOTIFICATIONS) {
            val callback = pendingPermissionResult
            pendingPermissionResult = null
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            callback?.success(granted)
        }
    }

    /// Сохраняет локальный файл в галерею (MediaStore на Android 10+).
    private fun saveMedia(call: MethodCall, result: MethodChannel.Result) {
        val rawPath = call.argument<String>("path")
        val name = call.argument<String>("name") ?: "neo_media"
        val mime = call.argument<String>("mime") ?: "application/octet-stream"
        val kind = call.argument<String>("kind") ?: "image"
        if (rawPath.isNullOrBlank()) {
            result.error("BAD_PATH", "Не указан файл для сохранения.", null)
            return
        }
        val src = File(rawPath)
        if (!src.isFile) {
            result.error("BAD_PATH", "Файл для сохранения не найден.", null)
            return
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val collection = if (kind == "video") {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                val relative = if (kind == "video") {
                    Environment.DIRECTORY_MOVIES + "/Grustnogram Neo"
                } else {
                    Environment.DIRECTORY_PICTURES + "/Grustnogram Neo"
                }
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val resolver = contentResolver
                val uri = resolver.insert(collection, values)
                if (uri == null) {
                    result.error("SAVE_FAILED", "Не удалось сохранить файл в галерею.", null)
                    return
                }
                try {
                    val out = resolver.openOutputStream(uri)
                    if (out == null) throw Exception("нет доступа к файлу")
                    out.use { stream -> src.inputStream().use { it.copyTo(stream) } }
                    values.clear()
                    values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                    resolver.update(uri, values, null, null)
                } catch (e: Exception) {
                    try { resolver.delete(uri, null, null) } catch (_: Exception) {}
                    throw e
                }
                result.success("ok")
            } else {
                val dir = File(
                    Environment.getExternalStoragePublicDirectory(
                        if (kind == "video") Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
                    ),
                    "Grustnogram Neo"
                )
                if (!dir.exists()) dir.mkdirs()
                val dest = File(dir, name)
                src.inputStream().use { input -> dest.outputStream().use { input.copyTo(it) } }
                MediaScannerConnection.scanFile(this, arrayOf(dest.absolutePath), arrayOf(mime), null)
                result.success("ok")
            }
        } catch (e: Exception) {
            result.error("SAVE_FAILED", "Не удалось сохранить файл: ${e.message}", null)
        }
    }

    /// Папка в кэше приложения, которую FileProvider отдаёт установщику.
    private fun updateDir(): File {
        val dir = File(cacheDir, "updates")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    private fun hex(bytes: ByteArray): String =
        bytes.joinToString("") { "%02x".format(it) }

    private fun fileSha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
            }
        }
        return hex(digest.digest())
    }

    private fun sha256(cert: ByteArray): String =
        hex(MessageDigest.getInstance("SHA-256").digest(cert))

    private fun signerDigests(archive: PackageInfo): List<String> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val info = archive.signingInfo ?: return emptyList()
            val signers = info.apkContentsSigners ?: return emptyList()
            return signers.map { sha256(it.toByteArray()) }
        }
        @Suppress("DEPRECATION")
        val signatures = archive.signatures ?: return emptyList()
        return signatures.map { sha256(it.toByteArray()) }
    }

    private fun installedSignerDigests(): List<String> {
        val info: PackageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(
                packageName,
                PackageManager.PackageInfoFlags.of(
                    PackageManager.GET_SIGNING_CERTIFICATES.toLong()
                )
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
        }
        return signerDigests(info)
    }

    private fun installApk(call: MethodCall, result: MethodChannel.Result) {
        val rawPath = call.argument<String>("path")
        if (rawPath.isNullOrBlank()) {
            result.error("BAD_PATH", "Не указан путь к APK.", null)
            return
        }
        val dir: File
        val file: File
        try {
            dir = updateDir().canonicalFile
            file = File(rawPath).canonicalFile
        } catch (e: Exception) {
            result.error("BAD_PATH", "Не удалось прочитать файл обновления.", e.message)
            return
        }
        if (!file.path.startsWith(dir.path + File.separator) || !file.isFile) {
            result.error(
                "BAD_PATH",
                "Файл обновления не найден. Скачайте его заново.",
                null
            )
            return
        }

        // Проверяем, что это действительно APK нашего приложения, а не
        // обрезанный файл или HTML-страница ошибки. Подписи архива
        // PackageManager отдаёт только при явном запросе
        // GET_SIGNING_CERTIFICATES (Android 9+) или GET_SIGNATURES
        // (до Android 9); с флагом 0 signingInfo пуст, и проверка ниже
        // ошибочно сообщала о неизвестном ключе.
        val archive = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageArchiveInfo(
                file.absolutePath,
                PackageManager.PackageInfoFlags.of(
                    PackageManager.GET_SIGNING_CERTIFICATES.toLong()
                )
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            packageManager.getPackageArchiveInfo(
                file.absolutePath,
                PackageManager.GET_SIGNING_CERTIFICATES
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageArchiveInfo(
                file.absolutePath,
                PackageManager.GET_SIGNATURES
            )
        }
        if (archive == null || archive.packageName != packageName) {
            result.error(
                "BAD_APK",
                "Файл повреждён или не является обновлением Grustnogram Neo. Скачайте его заново.",
                null
            )
            return
        }

        // Контрольная сумма из релиза GitHub (поле digest): отсекает
        // повреждённый или подменённый при скачивании файл.
        val expectedSha = call.argument<String>("sha256")?.trim()?.lowercase().orEmpty()
        if (expectedSha.isNotEmpty()) {
            if (!Regex("^[0-9a-f]{64}$").matches(expectedSha)) {
                result.error(
                    "BAD_HASH",
                    "В релизе указана некорректная контрольная сумма APK. Скачайте обновление с GitHub вручную.",
                    null
                )
                return
            }
            val actualSha = try {
                fileSha256(file)
            } catch (e: Exception) {
                result.error(
                    "BAD_HASH",
                    "Не удалось проверить файл обновления. Скачайте его заново.",
                    e.message
                )
                return
            }
            if (actualSha != expectedSha) {
                result.error(
                    "BAD_HASH",
                    "Файл обновления повреждён: контрольная сумма не совпадает. Скачайте его заново.",
                    null
                )
                return
            }
        }

        // Подпись APK должна совпадать с закреплённым сертификатом релизного
        // ключа, а установленное приложение — иметь ту же подпись (иначе
        // Android всё равно не установит обновление поверх).
        val apkSigners = signerDigests(archive)
        if (apkSigners.size != 1 || apkSigners[0] != PINNED_CERT_SHA256) {
            result.error(
                "SIGNATURE_MISMATCH",
                "Обновление подписано неизвестным ключом и не будет установлено. Скачайте APK из официального раздела Releases.",
                null
            )
            return
        }
        val installedSigners = try {
            installedSignerDigests()
        } catch (e: Exception) {
            emptyList()
        }
        if (installedSigners.isNotEmpty() && !installedSigners.contains(PINNED_CERT_SHA256)) {
            result.error(
                "SIGNATURE_CHANGED",
                "Установленная версия подписана другим ключом. Удалите приложение и установите APK из раздела Releases заново — дальше обновления будут ставиться поверх.",
                null
            )
            return
        }

        // Android 8+ требует отдельное разрешение на установку из этого
        // источника. Открываем нужный экран настроек и просим нажать
        // «Установить» ещё раз после возвращения в приложение.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            try {
                val settings = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(settings)
                result.success("permission_required")
            } catch (e: Exception) {
                result.error(
                    "NO_SETTINGS",
                    "Не удалось открыть настройки разрешения установки. Разрешите установку из этого источника в настройках Android вручную.",
                    e.message
                )
            }
            return
        }

        try {
            val uri = FileProvider.getUriForFile(this, packageName + AUTHORITY_SUFFIX, file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success("started")
        } catch (e: Exception) {
            result.error(
                "NO_INSTALLER",
                "Не удалось открыть системный установщик Android.",
                e.message
            )
        }
    }
}
