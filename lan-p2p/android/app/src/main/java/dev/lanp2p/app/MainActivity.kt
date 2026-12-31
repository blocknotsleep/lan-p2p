package dev.lanp2p.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.core.content.edit
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.io.File

class MainActivity : ComponentActivity() {
    private val model by viewModels<TransferModel>()
    private var pickPeer: String? = null
    private var startReceiver = false
    private var exportFile: File? = null

    private val pick = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        model.picked(uri, pickPeer)
        pickPeer = null
    }
    private val export = registerForActivityResult(ActivityResultContracts.CreateDocument("*/*")) { uri ->
        exportFile?.let { if (uri != null) model.export(it, uri) }
        exportFile = null
    }
    private val scan = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == RESULT_OK) {
            result.data?.getStringExtra("invite")?.let { model.handle(Act.PairInvite(it)) }
        }
    }
    private val camera = registerForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed) launchScanner() else model.notify("无法访问相机", "也可以手动输入配对码")
    }
    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        model.grantNotifications(startReceiver && allowed)
        startReceiver = false
        if (!allowed) model.notify("通知未开启", "仍可从应用内收发文件")
    }

    @OptIn(ExperimentalComposeUiApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        L10n.init(this)
        enableEdgeToEdge()
        pickPeer = savedInstanceState?.getString("pickPeer")
        startReceiver = savedInstanceState?.getBoolean("startReceiver") ?: false
        exportFile = savedInstanceState?.getString("export")?.let(::File)
        if (savedInstanceState == null) route(intent)
        setContent {
            val ui by model.ui.collectAsStateWithLifecycle()
            LaunchedEffect(ui.busy, ui.tasks.isNotEmpty()) {
                if (ui.busy || ui.tasks.isNotEmpty()) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            MaterialTheme(colorScheme = appColorScheme()) {
                Box(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
                    ComposeHome(ui, ::act)
                    ComposeSheets(ui, ::act)
                }
                BackHandler(enabled = ui.shared != null && ui.sheet == null) {
                    if (!ui.busy) act(Act.CloseShare)
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        model.attach()
    }

    override fun onPause() {
        model.detach()
        super.onPause()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("pickPeer", pickPeer)
        outState.putBoolean("startReceiver", startReceiver)
        outState.putString("export", exportFile?.path)
        super.onSaveInstanceState(outState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        route(intent)
    }

    private fun route(input: Intent) {
        if (input.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        if (input.action == TransferNotices.LIST) {
            model.handle(Act.Show(Sheet.TASKS))
        }
    }

    private fun launchScanner() {
        scan.launch(Intent(this, ScanActivity::class.java))
    }

    private fun enableNotifications(background: Boolean) {
        val settings = getPreferences(MODE_PRIVATE)
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            (!settings.getBoolean("asked", false) ||
                shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS))) {
            startReceiver = background
            settings.edit { putBoolean("asked", true) }
            permission.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
        }
    }

    private fun act(action: Act) {
        when (action) {
            Act.Scan -> {
                model.dismiss()
                if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) launchScanner()
                else camera.launch(Manifest.permission.CAMERA)
            }
            Act.Pick -> {
                pickPeer = model.pick() ?: return
                pick.launch(arrayOf("*/*"))
            }
            Act.CloseShare -> { model.handle(action); finish() }
            Act.ToggleBackground -> {
                val state = model.ui.value
                if (!state.background && !state.notifications) enableNotifications(true) else model.handle(action)
            }
            Act.EnableNotifications -> enableNotifications(false)
            Act.NoticeClick -> {
                val file = model.privateExport()
                if (file != null) {
                    exportFile = file
                    export.launch(file.name)
                } else model.handle(action)
            }
            is Act.VaultPreview -> {
                val file = FileVault.fileFor(this, action.relPath) ?: return
                if (!file.isFile) { model.notify("文件不存在"); return }
                val uri = FileVault.contentUri(this, file)
                val open = Intent(Intent.ACTION_VIEW).setDataAndType(uri, Transfers.mime(file))
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                val chooser = Intent.createChooser(open, if (L10n.isEnglish) "Open with…" else "用其他应用打开")
                    .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(componentName))
                runCatching { startActivity(chooser) }.onFailure {
                    model.notify("没有可用的外部打开应用", "可选择「导出到…」后打开")
                }
            }
            is Act.VaultExport -> {
                val file = FileVault.fileFor(this, action.relPath) ?: return
                if (!file.isFile) { model.notify("文件不存在"); return }
                exportFile = file
                export.launch(file.name)
            }
            is Act.Open -> {
                val uri = action.uri.toUri()
                if (uri.scheme != "content") return
                val open = Intent(Intent.ACTION_VIEW).setDataAndType(uri, Transfers.mime(File(action.name)))
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                val chooser = Intent.createChooser(open, "打开文件")
                    .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(componentName))
                runCatching { startActivity(chooser) }.onFailure {
                    model.notify("无法打开文件", "请在下载目录查看")
                }
            }
            else -> model.handle(action)
        }
    }
}
