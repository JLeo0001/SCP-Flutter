package com.jleoz.scp

import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.ActionMode
import android.view.KeyEvent
import android.view.WindowManager
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    /// 阅读页框选文字时由 Dart 侧开启:吞掉系统文字选择菜单(ActionMode),
    /// 改用应用内 Win11 风格框选菜单。Dart 侧通过 scp_app/selection_gate 控制。
    private var suppressSelectionMenu = false
    private var volumeKeyPagingEnabled = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private var ttsChannel: MethodChannel? = null
    private var readerKeysChannel: MethodChannel? = null
    private var widgetChannel: MethodChannel? = null
    private var pendingWidgetAction: Map<String, String>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "scp_app/selection_gate")
            .setMethodCallHandler { call, result ->
                if (call.method == "setSuppress") {
                    suppressSelectionMenu = call.argument<Boolean>("value") ?: false
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }

        // 阅读设置「屏幕常亮」:由 Dart 侧开关窗口 FLAG_KEEP_SCREEN_ON
        MethodChannel(messenger, "scp_app/system_flags")
            .setMethodCallHandler { call, result ->
                if (call.method == "setKeepScreenOn") {
                    val on = call.argument<Boolean>("value") ?: false
                    runOnUiThread {
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }

        // 图片/金句卡片保存至系统相册（兼容 Android 10+ MediaStore 无需存储权限）
        MethodChannel(messenger, "scp_app/media_save")
            .setMethodCallHandler { call, result ->
                if (call.method == "saveImage") {
                    val bytes = call.argument<ByteArray>("bytes")
                    val name = call.argument<String>("name") ?: "scp_${System.currentTimeMillis()}.png"
                    val mime = call.argument<String>("mimeType") ?: "image/png"
                    if (bytes == null || bytes.isEmpty()) {
                        result.error("EMPTY", "图片数据为空", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val savedPath = saveImageToGallery(bytes, name, mime)
                            mainHandler.post { result.success(savedPath) }
                        } catch (e: Throwable) {
                            mainHandler.post { result.error("SAVE_FAILED", e.message ?: "保存失败", null) }
                        }
                    }.start()
                } else {
                    result.notImplemented()
                }
            }



        // WebView Cookie 读取通道（可读取 HttpOnly 的 WIKIDOT_SESSION_ID 等登录凭证）
        MethodChannel(messenger, "scp_app/webview_cookies")
            .setMethodCallHandler { call, result ->
                val cm = CookieManager.getInstance()
                when (call.method) {
                    "getCookies" -> {
                        try {
                            cm.flush()
                            val urls = call.argument<List<String>>("urls") ?: emptyList()
                            val merged = LinkedHashMap<String, String>()
                            for (u in urls) {
                                val raw = cm.getCookie(u) ?: continue
                                for (part in raw.split(";")) {
                                    val trimmed = part.trim()
                                    val eq = trimmed.indexOf('=')
                                    if (eq > 0) {
                                        val k = trimmed.substring(0, eq).trim()
                                        val v = trimmed.substring(eq + 1).trim()
                                        if (k.isNotEmpty()) merged[k] = v
                                    }
                                }
                            }
                            val header = merged.entries.joinToString("; ") { "${it.key}=${it.value}" }
                            result.success(header)
                        } catch (e: Throwable) {
                            result.success("")
                        }
                    }
                    "clearCookies" -> {
                        try {
                            cm.removeAllCookies(null)
                            cm.flush()
                            result.success(true)
                        } catch (_: Throwable) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 音量键翻屏通道
        val keysCh = MethodChannel(messenger, "scp_app/reader_keys")
        readerKeysChannel = keysCh
        keysCh.setMethodCallHandler { call, result ->
            if (call.method == "setVolumeKeyPaging") {
                volumeKeyPagingEnabled = call.argument<Boolean>("enabled") ?: false
                result.success(null)
            } else {
                result.notImplemented()
            }
        }

        // 桌面小组件数据同步与深链动作通道
        val wCh = MethodChannel(messenger, "scp_app/home_widget")
        widgetChannel = wCh
        captureWidgetIntent(intent)
        wCh.setMethodCallHandler { call, result ->
            when (call.method) {
                "updateLastRead" -> {
                    val title = call.argument<String>("title") ?: ""
                    val link = call.argument<String>("link") ?: ""
                    ScpHomeWidgetProvider.saveLastRead(this, title, link)
                    result.success(true)
                }
                "consumePendingAction" -> {
                    val data = pendingWidgetAction
                    pendingWidgetAction = null
                    result.success(data)
                }
                else -> result.notImplemented()
            }
        }

        // 离线 TTS 原生 AudioTrack + 前台媒体通知通道（支持息屏/后台播放）
        val channel = MethodChannel(messenger, "scp_app/tts_audio")
        ttsChannel = channel
        TtsPlaybackService.onControlCallback = { action ->
            mainHandler.post {
                ttsChannel?.invokeMethod("onControl", mapOf("action" to action))
            }
        }
        TtsPlaybackService.onCompleteCallback = { id ->
            mainHandler.post {
                ttsChannel?.invokeMethod("onComplete", mapOf("id" to id))
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "playPcm" -> {
                    val pcm = call.argument<ByteArray>("pcm")
                    val sr = call.argument<Int>("sampleRate") ?: 24000
                    val title = call.argument<String>("title") ?: "SCP 离线听书"
                    val subtitle = call.argument<String>("subtitle") ?: ""
                    val id = call.argument<Int>("id") ?: 0
                    if (pcm == null || pcm.isEmpty()) {
                        result.error("EMPTY", "PCM 数据为空", null)
                        return@setMethodCallHandler
                    }
                    ensureTtsService { svc ->
                        svc.playPcm(pcm, sr, title, subtitle, id)
                    }
                    result.success(true)
                }
                "pause" -> {
                    TtsPlaybackService.instance?.pausePlayback()
                    result.success(true)
                }
                "resume" -> {
                    TtsPlaybackService.instance?.resumePlayback()
                    result.success(true)
                }
                "stop" -> {
                    TtsPlaybackService.instance?.stopPlayback()
                    result.success(true)
                }
                "updateMeta" -> {
                    val title = call.argument<String>("title") ?: ""
                    val subtitle = call.argument<String>("subtitle") ?: ""
                    val playing = call.argument<Boolean>("playing") ?: true
                    TtsPlaybackService.instance?.updateMeta(title, subtitle, playing)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun ensureTtsService(onReady: (TtsPlaybackService) -> Unit) {
        val existing = TtsPlaybackService.instance
        if (existing != null) {
            onReady(existing)
            return
        }
        val intent = Intent(this, TtsPlaybackService::class.java)
        try {
            startService(intent)
        } catch (_: Throwable) {
        }
        fun poll(attempt: Int) {
            val svc = TtsPlaybackService.instance
            if (svc != null) {
                onReady(svc)
            } else if (attempt < 20) {
                mainHandler.postDelayed({ poll(attempt + 1) }, 25)
            }
        }
        poll(0)
    }

    private fun saveImageToGallery(bytes: ByteArray, fileName: String, mimeType: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/SCP基金会")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法创建相册条目")
            resolver.openOutputStream(uri)?.use { out ->
                out.write(bytes)
                out.flush()
            } ?: throw IllegalStateException("无法写入相册")
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return "Pictures/SCP基金会/$fileName"
        } else {
            @Suppress("DEPRECATION")
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                "SCP基金会"
            )
            if (!dir.exists()) dir.mkdirs()
            val file = File(dir, fileName)
            FileOutputStream(file).use { it.write(bytes) }
            MediaScannerConnection.scanFile(this, arrayOf(file.absolutePath), arrayOf(mimeType), null)
            return file.absolutePath
        }
    }


    private fun captureWidgetIntent(intent: Intent?) {
        val action = intent?.getStringExtra(ScpHomeWidgetProvider.EXTRA_WIDGET_ACTION) ?: return
        val link = intent.getStringExtra(ScpHomeWidgetProvider.EXTRA_WIDGET_LINK) ?: ""
        val title = intent.getStringExtra(ScpHomeWidgetProvider.EXTRA_WIDGET_TITLE) ?: ""
        val payload = mapOf("action" to action, "link" to link, "title" to title)
        if (widgetChannel != null) {
            mainHandler.post {
                widgetChannel?.invokeMethod("onWidgetAction", payload)
            }
        } else {
            pendingWidgetAction = payload
        }
        intent.removeExtra(ScpHomeWidgetProvider.EXTRA_WIDGET_ACTION)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureWidgetIntent(intent)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (volumeKeyPagingEnabled) {
            if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP || event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) {
                if (event.action == KeyEvent.ACTION_DOWN) {
                    val dir = if (event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) "down" else "up"
                    readerKeysChannel?.invokeMethod("onVolumeKey", mapOf("dir" to dir))
                }
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onActionModeStarted(mode: ActionMode) {
        if (suppressSelectionMenu) {
            mode.finish()
        }
        super.onActionModeStarted(mode)
    }
}
