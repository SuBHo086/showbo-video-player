package app.showbo.showbo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.MediaStore
import android.util.Size

/**
 * Keeps music playing with the screen off or the app in the background: a media notification with
 * lock-screen controls, headset buttons, pausing for calls and other apps (audio focus), and pausing
 * when headphones are unplugged. Playback itself stays in the app; this only shows state and relays buttons.
 */
class MediaService : Service() {
    data class State(val title: String, val artist: String, val songId: Long, val playing: Boolean, val positionMs: Long, val durationMs: Long)

    companion object {
        /** Set by MainActivity: forwards "play", "pause", "next", "prev", "stop", "seek" to the app. */
        @Volatile var listener: ((String, Long) -> Unit)? = null
        @Volatile private var state: State? = null
        private var instance: MediaService? = null
        private const val CHANNEL = "playback"
        private const val NOTE_ID = 42

        fun update(ctx: Context, s: State) {
            state = s
            instance?.refresh() ?: Intent(ctx, MediaService::class.java).let {
                if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(it) else ctx.startService(it)
            }
        }

        fun stop(ctx: Context) {
            state = null
            ctx.stopService(Intent(ctx, MediaService::class.java))
        }
    }

    private lateinit var session: MediaSession
    private val main = Handler(Looper.getMainLooper())
    private val audio by lazy { getSystemService(AUDIO_SERVICE) as AudioManager }
    private var focusRequest: AudioFocusRequest? = null
    private var hasFocus = false
    private var resumeOnGain = false
    private var art: Bitmap? = null
    private var artFor = Long.MIN_VALUE
    private var shown: State? = null

    private fun send(action: String, pos: Long = 0) {
        val l = listener
        if (l == null && action == "stop") stopSelf() else l?.invoke(action, pos)
    }

    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) = send("pause")
    }

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                hasFocus = false
                resumeOnGain = false
                send("pause")
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> { // a call or a voice message: resume afterwards
                resumeOnGain = state?.playing == true
                send("pause")
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                if (resumeOnGain) send("play")
                resumeOnGain = false
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Playing music", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
            )
        }
        session = MediaSession(this, "ShowBo").apply {
            @Suppress("DEPRECATION") setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS)
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() = send("play")
                override fun onPause() = send("pause")
                override fun onSkipToNext() = send("next")
                override fun onSkipToPrevious() = send("prev")
                override fun onStop() = send("stop")
                override fun onSeekTo(pos: Long) = send("seek", pos)
            })
            isActive = true
        }
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(noisy, filter, RECEIVER_NOT_EXPORTED) else registerReceiver(noisy, filter)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.action?.let { send(it) } // a notification button
        if (state == null) {
            // Started but already stopped again (the app closed or a second window opened). Android still requires startForeground()
            // after startForegroundService(), or the app is killed with ForegroundServiceDidNotStartInTimeException.
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else @Suppress("DEPRECATION") Notification.Builder(this)
            val n = b.setSmallIcon(R.drawable.ic_notification).setContentTitle("ShowBo").build()
            if (Build.VERSION.SDK_INT >= 29) startForeground(NOTE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK) else startForeground(NOTE_ID, n)
            stopSelf()
            return START_NOT_STICKY
        }
        refresh()
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        abandonFocus()
        runCatching { unregisterReceiver(noisy) }
        session.release()
        instance = null
        super.onDestroy()
    }

    fun refresh() {
        val s = state ?: run { stopSelf(); return }
        if (s.playing && !hasFocus) requestFocus()
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_SKIP_TO_NEXT or
                        PlaybackState.ACTION_SKIP_TO_PREVIOUS or PlaybackState.ACTION_SEEK_TO or PlaybackState.ACTION_STOP,
                )
                .setState(if (s.playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED, s.positionMs, if (s.playing) 1f else 0f)
                .build(),
        )
        if (s.songId != artFor) {
            artFor = s.songId
            art = null
            Thread { // cover art is read off the main thread, then shown
                val b = loadArt(s.songId)
                main.post { if (artFor == s.songId) { art = b; shown = null; refresh() } }
            }.start()
        }
        if (shown?.copy(positionMs = 0) == s.copy(positionMs = 0)) return // only the position moved
        shown = s
        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, s.title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, s.artist)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, s.durationMs)
                .apply { art?.let { putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, it) } }
                .build(),
        )
        val n = notification(s)
        if (Build.VERSION.SDK_INT >= 29) startForeground(NOTE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK) else startForeground(NOTE_ID, n)
    }

    private fun notification(s: State): Notification {
        fun pending(action: String) = PendingIntent.getService(
            this, action.hashCode(), Intent(this, MediaService::class.java).setAction(action), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        @Suppress("DEPRECATION")
        fun action(icon: Int, label: String, action: String) = Notification.Action.Builder(icon, label, pending(action)).build()
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else @Suppress("DEPRECATION") Notification.Builder(this)
        return b.setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(s.title)
            .setContentText(s.artist)
            .setLargeIcon(art)
            .setContentIntent(open)
            .setDeleteIntent(pending("stop"))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(s.playing)
            .setShowWhen(false)
            .addAction(action(android.R.drawable.ic_media_previous, "Previous", "prev"))
            .addAction(if (s.playing) action(android.R.drawable.ic_media_pause, "Pause", "pause") else action(android.R.drawable.ic_media_play, "Play", "play"))
            .addAction(action(android.R.drawable.ic_media_next, "Next", "next"))
            .addAction(action(android.R.drawable.ic_menu_close_clear_cancel, "Close", "stop"))
            .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken).setShowActionsInCompactView(0, 1, 2))
            .build()
    }

    private fun loadArt(id: Long): Bitmap? = if (Build.VERSION.SDK_INT < 29) null else runCatching {
        contentResolver.loadThumbnail(ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id), Size(512, 512), null)
    }.getOrNull()

    private fun requestFocus() {
        hasFocus = if (Build.VERSION.SDK_INT >= 26) {
            val r = focusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setOnAudioFocusChangeListener(focusListener)
                .build().also { focusRequest = it }
            audio.requestAudioFocus(r) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        } else {
            @Suppress("DEPRECATION") audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        }
    }

    private fun abandonFocus() {
        if (Build.VERSION.SDK_INT >= 26) focusRequest?.let { audio.abandonAudioFocusRequest(it) } else @Suppress("DEPRECATION") audio.abandonAudioFocus(focusListener)
        hasFocus = false
    }
}
