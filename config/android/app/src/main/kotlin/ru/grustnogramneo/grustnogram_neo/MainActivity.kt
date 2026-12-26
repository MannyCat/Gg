package ru.grustnogramneo.grustnogram_neo

import android.content.ContentValues
import android.content.Intent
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

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "neo/updates"
        private const val SAVE_CHANNEL = "neo/save"
        private const val AUTHORITY_SUFFIX = ".neo.updates"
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
        // обрезанный файл или HTML-страница ошибки.
        val archive = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageArchiveInfo(
                file.absolutePath,
                PackageManager.PackageInfoFlags.of(0)
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageArchiveInfo(file.absolutePath, 0)
        }
        if (archive == null || archive.packageName != packageName) {
            result.error(
                "BAD_APK",
                "Файл повреждён или не является обновлением Grustnogram Neo. Скачайте его заново.",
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
