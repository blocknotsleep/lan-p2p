package dev.lanp2p.app

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal enum class FileCategory(val zh: String, val en: String, val badge: String, val tintHex: Long) {
    ALL("全部", "All", "ALL", 0xFF007AFF),
    FOLDER("文件夹", "Folders", "DIR", 0xFF007AFF),
    IMAGE("图片", "Images", "IMG", 0xFFAF52DE),
    VIDEO("视频", "Videos", "VID", 0xFFFF3B30),
    AUDIO("音频", "Audio", "AUD", 0xFFFF2D55),
    PDF("PDF", "PDF", "PDF", 0xFFE53935),
    DOCUMENT("文档", "Docs", "DOC", 0xFF007AFF),
    SPREADSHEET("表格", "Sheets", "XLS", 0xFF1E8E3E),
    PRESENTATION("演示", "Slides", "PPT", 0xFFFF9500),
    CODE("代码", "Code", "CODE", 0xFF5856D6),
    ARCHIVE("压缩包", "Archives", "ZIP", 0xFF30B0C7),
    OTHER("其他", "Other", "FILE", 0xFF8E8E93);

    fun label(): String = if (L10n.isEnglish) en else zh

    companion object {
        fun classify(filename: String): FileCategory {
            val dot = filename.lastIndexOf('.')
            val ext = if (dot >= 0 && dot < filename.lastIndex) {
                filename.substring(dot + 1).lowercase(Locale.ROOT)
            } else ""
            return when (ext) {
                "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "svg", "tif", "tiff", "raw", "dng", "ico", "avif" -> IMAGE
                "mp4", "mov", "m4v", "mkv", "avi", "webm", "flv", "wmv", "ts", "3gp" -> VIDEO
                "mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "wma", "aiff" -> AUDIO
                "pdf" -> PDF
                "doc", "docx", "rtf", "pages", "txt", "md", "markdown", "odt", "epub" -> DOCUMENT
                "xls", "xlsx", "csv", "tsv", "numbers", "ods" -> SPREADSHEET
                "ppt", "pptx", "key", "odp" -> PRESENTATION
                "swift", "kt", "java", "rs", "py", "js", "ts", "tsx", "jsx", "c", "cpp", "h", "hpp", "go",
                "html", "css", "json", "yaml", "yml", "toml", "xml", "sql", "sh", "gradle", "plist", "ini", "conf", "log" -> CODE
                "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg", "iso", "apk", "ipa" -> ARCHIVE
                else -> OTHER
            }
        }
    }
}

internal enum class VaultSort(val zh: String, val en: String) {
    NEWEST("最新", "Newest"),
    NAME("名称", "Name"),
    SIZE("大小", "Size");

    fun label(): String = if (L10n.isEnglish) en else zh
}

internal data class VaultEntry(
    val relativePath: String,
    val name: String,
    val size: Long,
    val category: FileCategory,
    val sender: String,
    val receivedAt: Long,
    val isDirectory: Boolean
) {
    val pathComponents: List<String>
        get() = relativePath.split('/').filter { it.isNotEmpty() }

    val parentComponents: List<String>
        get() = if (pathComponents.size <= 1) emptyList() else pathComponents.dropLast(1)
}

/** App-private Vault storage (`filesDir/Vault/YYYY-MM-DD/[subfolder]/`) with self-built JSON index. */
internal object FileVault {
    private const val INDEX_FILE = "vault_index.json"
    private val FORBIDDEN = setOf('\\', '/', ':', '*', '?', '"', '<', '>', '|', '\u0000')
    private data class Meta(val sender: String, val receivedAt: Long)

    @JvmStatic
    fun root(context: Context): File {
        val dir = File(context.applicationContext.filesDir, "Vault")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    private fun indexFile(context: Context): File =
        File(context.applicationContext.noBackupFilesDir, INDEX_FILE)

    @JvmStatic
    fun today(): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())

    @JvmStatic
    fun validComponent(raw: String): Boolean {
        if (raw.isEmpty() || raw.toByteArray(Charsets.UTF_8).size > 240) return false
        if (raw.startsWith('.') || raw.endsWith('.') || raw.contains("..")) return false
        if (raw.trim() != raw) return false
        return raw.all { ch -> ch !in FORBIDDEN && !ch.isISOControl() }
    }

    @JvmStatic
    fun splitExtension(filename: String): Pair<String, String> {
        val dot = filename.lastIndexOf('.')
        if (dot <= 0) return filename to ""
        return filename.substring(0, dot) to filename.substring(dot)
    }

    @JvmStatic
    fun targetDir(context: Context, subfolder: String?): File {
        val base = root(context).canonicalFile
        val dayDir = File(base, today())
        val trimmed = subfolder?.trim().orEmpty()
        val dest = if (trimmed.isEmpty()) {
            dayDir
        } else {
            require(validComponent(trimmed)) { "文件夹名称不合法，请勿包含路径符号或以句点开头" }
            File(dayDir, trimmed)
        }
        if (!dest.exists()) dest.mkdirs()
        val canonical = dest.canonicalFile
        val expectedParent = if (trimmed.isEmpty()) base else dayDir.canonicalFile
        check(canonical.parentFile == expectedParent) { "接收目录路径无效" }
        return canonical
    }

    @JvmStatic
    fun recordReceived(context: Context, file: File, sender: String) {
        val rootPath = root(context).canonicalFile.path
        val filePath = file.canonicalFile.path
        if (!filePath.startsWith("$rootPath/")) return
        val rel = filePath.removePrefix("$rootPath/")
        val meta = loadMeta(context).toMutableMap()
        meta[rel] = Meta(sender, System.currentTimeMillis())
        saveMeta(context, meta)
        VaultDocumentsProvider.notifyChanged(context)
    }

    fun fileFor(context: Context, relativePath: String): File? {
        val base = root(context).canonicalFile
        val candidate = File(base, relativePath).canonicalFile
        if (!candidate.path.startsWith("${base.path}/")) return null
        return candidate
    }

    @JvmStatic
    fun contentUri(context: Context, file: File): Uri =
        FileProvider.getUriForFile(context, "${context.packageName}.vaultprovider", file)

    fun reconcile(context: Context): List<VaultEntry> {
        val base = root(context).canonicalFile
        val basePath = base.path
        val meta = loadMeta(context).toMutableMap()
        val found = mutableListOf<VaultEntry>()
        val live = mutableSetOf<String>()

        fun walk(dir: File) {
            val children = dir.listFiles() ?: return
            for (child in children) {
                if (child.name.startsWith('.')) continue
                val canonical = runCatching { child.canonicalFile }.getOrNull() ?: continue
                if (!canonical.path.startsWith("$basePath/")) continue
                val rel = canonical.path.removePrefix("$basePath/")
                live.add(rel)
                if (canonical.isDirectory) {
                    val saved = meta[rel]
                    found.add(
                        VaultEntry(
                            relativePath = rel,
                            name = canonical.name,
                            size = 0L,
                            category = FileCategory.FOLDER,
                            sender = saved?.sender.orEmpty(),
                            receivedAt = saved?.receivedAt ?: canonical.lastModified(),
                            isDirectory = true
                        )
                    )
                    walk(canonical)
                } else if (canonical.isFile) {
                    val saved = meta[rel]
                    found.add(
                        VaultEntry(
                            relativePath = rel,
                            name = canonical.name,
                            size = canonical.length(),
                            category = FileCategory.classify(canonical.name),
                            sender = saved?.sender.orEmpty(),
                            receivedAt = saved?.receivedAt ?: canonical.lastModified(),
                            isDirectory = false
                        )
                    )
                }
            }
        }
        walk(base)

        val trimmedMeta = meta.filterKeys { it in live }
        if (trimmedMeta.size != meta.size) saveMeta(context, trimmedMeta)

        val files = found.filter { !it.isDirectory }
        return found.map { item ->
            if (!item.isDirectory) item
            else {
                val prefix = "${item.relativePath}/"
                val total = files.filter { it.relativePath.startsWith(prefix) }.sumOf { it.size }
                item.copy(size = total)
            }
        }
    }

    fun childCount(all: List<VaultEntry>, directory: VaultEntry): Int {
        val prefix = "${directory.relativePath}/"
        return all.count { !it.isDirectory && it.relativePath.startsWith(prefix) }
    }

    fun entries(
        all: List<VaultEntry>,
        folderPath: List<String>,
        query: String,
        category: FileCategory,
        sort: VaultSort
    ): List<VaultEntry> {
        val q = query.trim().lowercase(Locale.ROOT)
        var list = if (q.isNotEmpty()) {
            all.filter {
                it.name.lowercase(Locale.ROOT).contains(q) ||
                    it.relativePath.lowercase(Locale.ROOT).contains(q) ||
                    it.sender.lowercase(Locale.ROOT).contains(q)
            }
        } else {
            all.filter { it.parentComponents == folderPath }
        }
        if (category != FileCategory.ALL) {
            list = list.filter { it.category == category }
        }
        val cmp = compareByDescending<VaultEntry> { it.isDirectory }.then(
            when (sort) {
                VaultSort.NEWEST -> compareByDescending<VaultEntry> { it.receivedAt }.thenBy { it.name.lowercase(Locale.ROOT) }
                VaultSort.NAME -> compareBy { it.name.lowercase(Locale.ROOT) }
                VaultSort.SIZE -> compareByDescending<VaultEntry> { it.size }.thenBy { it.name.lowercase(Locale.ROOT) }
            }
        )
        return list.sortedWith(cmp)
    }

    fun rename(context: Context, relativePath: String, newName: String): Result<Unit> = runCatching {
        val clean = newName.trim()
        require(validComponent(clean)) { "名称不合法，请勿包含路径符号或以句点开头" }
        val oldFile = fileFor(context, relativePath) ?: error("路径无效")
        require(oldFile.exists()) { "文件不存在" }
        val newFile = File(oldFile.parentFile, clean)
        require(!newFile.exists()) { "同名文件或文件夹已存在" }
        check(oldFile.renameTo(newFile)) { "重命名失败" }

        val parts = relativePath.split('/').dropLast(1) + clean
        val newRel = parts.joinToString("/")
        val meta = loadMeta(context).toMutableMap()
        val updated = linkedMapOf<String, Meta>()
        val prefix = "$relativePath/"
        for ((k, v) in meta) {
            when {
                k == relativePath -> updated[newRel] = v
                k.startsWith(prefix) -> updated["$newRel/${k.removePrefix(prefix)}"] = v
                else -> updated[k] = v
            }
        }
        saveMeta(context, updated)
        VaultDocumentsProvider.notifyChanged(context)
    }

    fun delete(context: Context, relativePath: String): Result<Unit> = runCatching {
        val target = fileFor(context, relativePath) ?: error("路径无效")
        if (target.exists()) {
            if (target.isDirectory) target.deleteRecursively() else target.delete()
        }
        val prefix = "$relativePath/"
        val meta = loadMeta(context).filterKeys { it != relativePath && !it.startsWith(prefix) }
        saveMeta(context, meta)
        VaultDocumentsProvider.notifyChanged(context)
    }

    private fun loadMeta(context: Context): Map<String, Meta> = runCatching {
        val file = indexFile(context)
        if (!file.isFile) return emptyMap()
        val arr = JSONArray(file.readText())
        buildMap {
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                put(obj.getString("path"), Meta(obj.optString("sender"), obj.optLong("time")))
            }
        }
    }.getOrDefault(emptyMap())

    private fun saveMeta(context: Context, meta: Map<String, Meta>) {
        runCatching {
            val arr = JSONArray()
            meta.forEach { (k, v) ->
                arr.put(JSONObject().put("path", k).put("sender", v.sender).put("time", v.receivedAt))
            }
            val file = indexFile(context)
            file.parentFile?.mkdirs()
            val tmp = File(file.parentFile, "$INDEX_FILE.tmp")
            tmp.writeText(arr.toString())
            tmp.renameTo(file)
        }
    }
}
