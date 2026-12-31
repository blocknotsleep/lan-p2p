package dev.lanp2p.app

import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import java.io.File
import java.io.FileNotFoundException

/**
 * Exposes the app-private Vault (`filesDir/Vault/`) as a read-only system DocumentsProvider
 * so third-party apps (WeChat, Chrome, Mail, Files) can browse, search, and pick received files directly.
 */
class VaultDocumentsProvider : DocumentsProvider() {
    companion object {
        const val AUTHORITY_SUFFIX = ".documents"
        private const val ROOT_ID = "lanp2p_vault"
        private const val ROOT_DOC_ID = ""

        private val DEFAULT_ROOT_PROJECTION = arrayOf(
            Root.COLUMN_ROOT_ID,
            Root.COLUMN_DOCUMENT_ID,
            Root.COLUMN_TITLE,
            Root.COLUMN_SUMMARY,
            Root.COLUMN_ICON,
            Root.COLUMN_FLAGS,
            Root.COLUMN_MIME_TYPES,
            Root.COLUMN_AVAILABLE_BYTES
        )

        private val DEFAULT_DOCUMENT_PROJECTION = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE,
            Document.COLUMN_LAST_MODIFIED,
            Document.COLUMN_FLAGS
        )

        @JvmStatic
        fun authority(context: Context): String = context.packageName + AUTHORITY_SUFFIX

        @JvmStatic
        fun notifyChanged(context: Context) {
            runCatching {
                val auth = authority(context)
                val resolver = context.applicationContext.contentResolver
                resolver.notifyChange(DocumentsContract.buildRootsUri(auth), null)
                resolver.notifyChange(DocumentsContract.buildChildDocumentsUri(auth, ROOT_DOC_ID), null)
            }
        }
    }

    override fun onCreate(): Boolean {
        context?.let { L10n.init(it.applicationContext) }
        return true
    }

    private fun ctx(): Context = context ?: throw FileNotFoundException("Provider context unavailable")

    private fun resolveFile(documentId: String): File {
        val app = ctx()
        val root = FileVault.root(app).canonicalFile
        if (documentId.isEmpty()) return root
        val file = FileVault.fileFor(app, documentId)
            ?: throw FileNotFoundException("Invalid document ID")
        if (!file.exists()) throw FileNotFoundException("Document not found")
        return file
    }

    private fun relativeId(file: File): String {
        val rootPath = FileVault.root(ctx()).canonicalFile.path
        val path = file.canonicalFile.path
        return if (path == rootPath) ROOT_DOC_ID else path.removePrefix("$rootPath/")
    }

    override fun queryRoots(projection: Array<out String>?): Cursor {
        val app = ctx()
        val result = MatrixCursor(projection ?: DEFAULT_ROOT_PROJECTION)
        val fileCount = FileVault.reconcile(app).count { !it.isDirectory }
        val title = if (L10n.isEnglish) "LAN P2P" else "局域互传"
        val summary = if (L10n.isEnglish) "Vault · $fileCount files" else "文件库 · $fileCount 个文件"
        val flags = Root.FLAG_LOCAL_ONLY or Root.FLAG_SUPPORTS_RECENTS or Root.FLAG_SUPPORTS_SEARCH
        result.newRow().apply {
            add(Root.COLUMN_ROOT_ID, ROOT_ID)
            add(Root.COLUMN_DOCUMENT_ID, ROOT_DOC_ID)
            add(Root.COLUMN_TITLE, title)
            add(Root.COLUMN_SUMMARY, summary)
            add(Root.COLUMN_ICON, R.drawable.mark)
            add(Root.COLUMN_FLAGS, flags)
            add(Root.COLUMN_MIME_TYPES, "*/*")
            add(Root.COLUMN_AVAILABLE_BYTES, FileVault.root(app).usableSpace)
        }
        return result
    }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor {
        val result = MatrixCursor(projection ?: DEFAULT_DOCUMENT_PROJECTION)
        includeFile(result, resolveFile(documentId), documentId)
        return result
    }

    override fun queryChildDocuments(
        parentDocumentId: String,
        projection: Array<out String>?,
        sortOrder: String?
    ): Cursor {
        val app = ctx()
        val parent = resolveFile(parentDocumentId)
        val result = MatrixCursor(projection ?: DEFAULT_DOCUMENT_PROJECTION)
        val children = parent.listFiles()
            ?.filter { !it.name.startsWith('.') }
            ?.sortedWith(
                compareByDescending<File> { it.isDirectory }
                    .thenByDescending { it.lastModified() }
                    .thenBy { it.name.lowercase() }
            )
            .orEmpty()
        for (child in children) {
            runCatching {
                val id = relativeId(child)
                includeFile(result, child, id)
            }
        }
        result.setNotificationUri(
            app.contentResolver,
            DocumentsContract.buildChildDocumentsUri(authority(app), parentDocumentId)
        )
        return result
    }

    override fun queryRecentDocuments(rootId: String, projection: Array<out String>?): Cursor {
        val app = ctx()
        val result = MatrixCursor(projection ?: DEFAULT_DOCUMENT_PROJECTION)
        val recent = FileVault.reconcile(app)
            .filter { !it.isDirectory }
            .sortedByDescending { it.receivedAt }
            .take(30)
        for (entry in recent) {
            val file = FileVault.fileFor(app, entry.relativePath) ?: continue
            if (file.isFile) includeFile(result, file, entry.relativePath)
        }
        return result
    }

    override fun querySearchDocuments(
        rootId: String,
        query: String,
        projection: Array<out String>?
    ): Cursor {
        val app = ctx()
        val q = query.trim().lowercase()
        val result = MatrixCursor(projection ?: DEFAULT_DOCUMENT_PROJECTION)
        val matches = FileVault.reconcile(app)
            .filter {
                !it.isDirectory && (
                    q.isEmpty() ||
                        it.name.lowercase().contains(q) ||
                        it.relativePath.lowercase().contains(q) ||
                        it.sender.lowercase().contains(q)
                    )
            }
            .sortedByDescending { it.receivedAt }
        for (entry in matches) {
            val file = FileVault.fileFor(app, entry.relativePath) ?: continue
            if (file.isFile) includeFile(result, file, entry.relativePath)
        }
        return result
    }

    override fun openDocument(
        documentId: String,
        mode: String,
        signal: CancellationSignal?
    ): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("Read-only provider")
        val file = resolveFile(documentId)
        if (!file.isFile) throw FileNotFoundException("Not a regular file")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    private fun includeFile(cursor: MatrixCursor, file: File, documentId: String) {
        val isDir = file.isDirectory
        val displayName = if (documentId.isEmpty()) {
            if (L10n.isEnglish) "LAN P2P Vault" else "局域互传文件库"
        } else {
            file.name
        }
        val mime = if (isDir) Document.MIME_TYPE_DIR else Transfers.mime(file)
        val size = if (isDir) 0L else file.length()
        cursor.newRow().apply {
            add(Document.COLUMN_DOCUMENT_ID, documentId)
            add(Document.COLUMN_DISPLAY_NAME, displayName)
            add(Document.COLUMN_MIME_TYPE, mime)
            add(Document.COLUMN_SIZE, size)
            add(Document.COLUMN_LAST_MODIFIED, file.lastModified())
            add(Document.COLUMN_FLAGS, 0)
        }
    }
}
