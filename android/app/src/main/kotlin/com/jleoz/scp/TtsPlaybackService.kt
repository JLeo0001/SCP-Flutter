package com.jleoz.scp

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * 离线绿豆 TTS 原生音频播放与前台媒体通知服务：
 * - 接收 WebView WASM 合成的 24kHz PCM16 音频，通过原生 AudioTrack 播放
 * - 持有前台通知与短时 Partial WakeLock，支持息屏 / 切后台持续听书
 * - 通知栏提供「上一句 / 暂停继续 / 下一句 / 停止」快捷控制并回调 Flutter
 */
class TtsPlaybackService : Service() {

    companion object {
        const val CHANNEL_ID = "scp_tts_playback"
        const val NOTIF_ID = 40417

        const val ACTION_PREV = "com.jleoz.scp.tts.PREV"
        const val ACTION_TOGGLE = "com.jleoz.scp.tts.TOGGLE"
        const val ACTION_NEXT = "com.jleoz.scp.tts.NEXT"
        const val ACTION_STOP = "com.jleoz.scp.tts.STOP"

        @Volatile
        var instance: TtsPlaybackService? = null

        @Volatile
        var onControlCallback: ((String) -> Unit)? = null

        @Volatile
        var onCompleteCallback: ((Int) -> Unit)? = null
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val playGen = AtomicInteger(0)
    private val isPaused = AtomicBoolean(false)
    private val isActive = AtomicBoolean(false)
    private val pauseLock = Object()

    @Volatile
    private var currentTrack: AudioTrack? = null

    private var wakeLock: PowerManager.WakeLock? = null
    private var currentTitle: String = "SCP 离线听书"
    private var currentSubtitle: String = "准备中…"

    override fun onCreate() {
        super.onCreate()
        instance = this
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PREV -> onControlCallback?.invoke("prev")
            ACTION_TOGGLE -> onControlCallback?.invoke("toggle")
            ACTION_NEXT -> onControlCallback?.invoke("next")
            ACTION_STOP -> {
                stopPlayback()
                onControlCallback?.invoke("stop")
            }
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        stopPlayback()
        executor.shutdownNow()
        if (instance === this) instance = null
        super.onDestroy()
    }

    fun playPcm(
        pcm16: ByteArray,
        sampleRate: Int,
        title: String,
        subtitle: String,
        utteranceId: Int
    ) {
        currentTitle = title.ifBlank { "SCP 离线听书" }
        currentSubtitle = subtitle
        isPaused.set(false)
        isActive.set(true)
        val gen = playGen.incrementAndGet()
        stopCurrentTrack()
        acquireWakeLock()
        startOrUpdateForeground(playing = true)

        executor.execute {
            if (playGen.get() != gen) return@execute
            var track: AudioTrack? = null
            try {
                val minBuf = AudioTrack.getMinBufferSize(
                    sampleRate,
                    AudioFormat.CHANNEL_OUT_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
                ).coerceAtLeast(4096)

                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
                val fmt = AudioFormat.Builder()
                    .setSampleRate(sampleRate)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()

                track = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    AudioTrack.Builder()
                        .setAudioAttributes(attrs)
                        .setAudioFormat(fmt)
                        .setTransferMode(AudioTrack.MODE_STREAM)
                        .setBufferSizeInBytes(minBuf * 2)
                        .build()
                } else {
                    @Suppress("DEPRECATION")
                    AudioTrack(
                        attrs,
                        fmt,
                        minBuf * 2,
                        AudioTrack.MODE_STREAM,
                        android.media.AudioManager.AUDIO_SESSION_ID_GENERATE
                    )
                }
                currentTrack = track
                track.play()

                val chunkSize = 4096
                var offset = 0
                while (offset < pcm16.size && playGen.get() == gen) {
                    while (isPaused.get() && playGen.get() == gen) {
                        synchronized(pauseLock) {
                            try {
                                pauseLock.wait(250)
                            } catch (_: InterruptedException) {
                                return@execute
                            }
                        }
                    }
                    if (playGen.get() != gen) break
                    val len = minOf(chunkSize, pcm16.size - offset)
                    val written = track.write(pcm16, offset, len)
                    if (written <= 0) break
                    offset += written
                }

                if (playGen.get() == gen) {
                    // 等待尾部缓冲播放完毕
                    try {
                        Thread.sleep(120)
                    } catch (_: InterruptedException) {
                    }
                }
                if (playGen.get() == gen) {
                    onCompleteCallback?.invoke(utteranceId)
                }
            } catch (_: Throwable) {
                if (playGen.get() == gen) {
                    onCompleteCallback?.invoke(utteranceId)
                }
            } finally {
                try {
                    track?.pause()
                    track?.flush()
                    track?.release()
                } catch (_: Throwable) {
                }
                if (currentTrack === track) currentTrack = null
            }
        }
    }

    fun pausePlayback() {
        isPaused.set(true)
        try {
            currentTrack?.pause()
        } catch (_: Throwable) {
        }
        releaseWakeLock()
        if (isActive.get()) {
            startOrUpdateForeground(playing = false)
        }
    }

    fun resumePlayback() {
        isPaused.set(false)
        try {
            currentTrack?.play()
        } catch (_: Throwable) {
        }
        acquireWakeLock()
        synchronized(pauseLock) {
            pauseLock.notifyAll()
        }
        if (isActive.get()) {
            startOrUpdateForeground(playing = true)
        }
    }

    fun updateMeta(title: String, subtitle: String, playing: Boolean) {
        if (title.isNotBlank()) currentTitle = title
        currentSubtitle = subtitle
        if (isActive.get()) {
            startOrUpdateForeground(playing = playing)
        }
    }

    fun stopPlayback() {
        isActive.set(false)
        isPaused.set(false)
        playGen.incrementAndGet()
        synchronized(pauseLock) {
            pauseLock.notifyAll()
        }
        stopCurrentTrack()
        releaseWakeLock()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun stopCurrentTrack() {
        val t = currentTrack
        currentTrack = null
        try {
            t?.pause()
            t?.flush()
            t?.stop()
        } catch (_: Throwable) {
        }
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "scp_app:tts_audio")
                wakeLock?.setReferenceCounted(false)
            }
            if (wakeLock?.isHeld == false) {
                // 单次最长持有 30 分钟，防止异常泄漏
                wakeLock?.acquire(30L * 60L * 1000L)
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Throwable) {
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val ch = NotificationChannel(
                CHANNEL_ID,
                "离线听书播放控制",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "SCP 离线语音朗读后台播放与通知栏控制"
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        }
    }

    private fun actionIntent(action: String, reqCode: Int): PendingIntent {
        val intent = Intent(this, TtsPlaybackService::class.java).apply {
            this.action = action
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        return PendingIntent.getService(this, reqCode, intent, flags)
    }

    private fun startOrUpdateForeground(playing: Boolean) {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPiFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val contentPi = PendingIntent.getActivity(this, 10, openIntent, contentPiFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val toggleLabel = if (playing) "暂停" else "继续"
        val toggleIcon = if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play

        builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(currentTitle)
            .setContentText(currentSubtitle.ifBlank { if (playing) "正在朗读…" else "已暂停" })
            .setContentIntent(contentPi)
            .setOngoing(playing)
            .setOnlyAlertOnce(true)
            .addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_media_previous,
                    "上一句",
                    actionIntent(ACTION_PREV, 11)
                ).build()
            )
            .addAction(
                Notification.Action.Builder(
                    toggleIcon,
                    toggleLabel,
                    actionIntent(ACTION_TOGGLE, 12)
                ).build()
            )
            .addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_media_next,
                    "下一句",
                    actionIntent(ACTION_NEXT, 13)
                ).build()
            )
            .addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "停止",
                    actionIntent(ACTION_STOP, 14)
                ).build()
            )

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            builder.setStyle(
                Notification.MediaStyle().setShowActionsInCompactView(0, 1, 2)
            )
        }

        val notification = builder.build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIF_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
            } else {
                startForeground(NOTIF_ID, notification)
            }
        } catch (_: Throwable) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(NOTIF_ID, notification)
        }
    }
}
