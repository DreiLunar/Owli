package com.example.owli

import android.animation.ValueAnimator
import android.app.AppOpsManager
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.provider.Settings
import android.text.TextUtils
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewOutlineProvider
import android.view.ViewTreeObserver
import android.view.WindowManager
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.view.animation.OvershootInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.min

/**
 * Foreground Android overlay service rendering Owli's floating Cosmic Study
 * Bubble, live Pomodoro ring, and 3-state Doomscroll Shield.
 *
 * - **Floating Orb & Pomodoro Ring (`PomodoroRingView`):** Displays an
 *   edge-snapping `64dp` mascot orb with a live Focus/Break countdown ring and
 *   pill synced from Flutter transitions and [PomodoroNotificationReceiver].
 * - **Quick Quiz Overlay:** Expands into a Cosmic flashcard sheet supporting
 *   tap-to-flip, swipe left/right ratings, SRS queueing back to Flutter, and
 *   an inline Pomodoro Pause/Resume/Reset footer.
 * - **3-State Doomscroll Shield:** Adapts behavior across `Focus` (immediate
 *   re-study nudges), `Break` (pauses nudges and gently notifies when Break
 *   ends), and `Idle` (time-based scroll threshold monitoring).
 */
class StudyBubbleService : Service() {

    private data class CachedFlashcard(
        val deckId: String,
        val deckTitle: String,
        val cardId: String,
        val front: String,
        val back: String,
    )

    private lateinit var windowManager: WindowManager
    private val mainHandler = Handler(Looper.getMainLooper())

    private var owliMascotBitmap: Bitmap? = null

    private var bubbleView: View? = null
    private var orbContainerView: FrameLayout? = null
    private var pomodoroRingView: PomodoroRingView? = null
    private var pomodoroPillView: TextView? = null
    private var dueBadgeView: TextView? = null
    private var bubbleParams: WindowManager.LayoutParams? = null

    private var speechBubbleView: View? = null
    private var quizOverlayView: View? = null
    private var quizScrimView: View? = null
    private var quizCardShellView: FrameLayout? = null
    private var quizContentView: LinearLayout? = null
    private var quizCardFaceView: View? = null
    private var quizPomodoroFooterView: LinearLayout? = null
    private var quizPomodoroDotView: View? = null
    private var quizPomodoroStatusTextView: TextView? = null
    private var quizPomodoroPrimaryBtnView: TextView? = null
    private var quizPomodoroResetBtnView: TextView? = null

    private var dueCards: MutableList<CachedFlashcard> = mutableListOf()
    private var currentCardIndex: Int = 0
    private var isCardFlipped: Boolean = false
    private var isFlipping: Boolean = false
    private var isSwipingOut: Boolean = false
    private var isAnimatingOverlay: Boolean = false
    private var activeNudgeBanner: String? = null
    private var previewOverride: Boolean = false
    private var pendingBubbleReturnRunnable: Runnable? = null

    private var bubbleEnabled: Boolean = false
    private var shieldEnabled: Boolean = false
    private var watchedPackages: Set<String> = emptySet()
    private var effectiveWatchedPackages: Set<String> = emptySet()
    private var thresholdMinutes: Int = 15
    private var shieldArmedAtMs: Long = 0L

    private var pomodoroActive: Boolean = false
    private var pomodoroRunning: Boolean = false
    private var pomodoroIsBreak: Boolean = false
    private var pomodoroRemainingSec: Int = 0
    private var pomodoroTotalSec: Int = 0
    private var pomodoroEndTimeMs: Long = 0L
    private var breakOverNudgeSentForEndTimeMs: Long = 0L
    private var breakPulsePhase: Boolean = false

    private var focusGraceStartMs: Long = 0L
    private var lastDetectedForegroundPackage: String? = null
    private var lastDetectedForegroundEventMs: Long = 0L
    private var lastForegroundQueryEndMs: Long = 0L
    private var watchedSessionCanonicalPackage: String? = null
    private var watchedSessionStartMs: Long = 0L
    private var lastLoggedForegroundPackage: String? = null
    private var loggedMissingUsageAccess: Boolean = false

    private val shieldPollRunnable = object : Runnable {
        override fun run() {
            checkDoomscrollShield()
            if (shieldEnabled && effectiveWatchedPackages.isNotEmpty()) {
                mainHandler.postDelayed(this, currentShieldPollIntervalMs())
            }
        }
    }

    private val pomodoroTickRunnable = object : Runnable {
        override fun run() {
            if (!pomodoroActive) return
            val now = System.currentTimeMillis()
            val remaining = computeEffectiveRemainingSeconds(now)

            if (pomodoroRunning && remaining <= 0) {
                val wasBreak = pomodoroIsBreak
                val completedEndTimeMs = pomodoroEndTimeMs
                pomodoroActive = false
                pomodoroRunning = false
                pomodoroRemainingSec = 0
                breakPulsePhase = false
                resetFocusGraceTracking()
                updatePomodoroBubbleVisuals()
                PomodoroNotificationManager.cancel(this@StudyBubbleService)
                OwliSoundManager.play(
                    this@StudyBubbleService,
                    OwliSoundManager.SOUND_POMODORO_DONE,
                )
                restartShieldPoller()
                if (
                    wasBreak &&
                    completedEndTimeMs > 0L &&
                    breakOverNudgeSentForEndTimeMs != completedEndTimeMs
                ) {
                    breakOverNudgeSentForEndTimeMs = completedEndTimeMs
                    handleBreakFinished(now)
                }
                return
            }

            if (pomodoroIsBreak && pomodoroRunning && remaining in 1..BREAK_FINAL_WARNING_SEC) {
                breakPulsePhase = !breakPulsePhase
            } else {
                breakPulsePhase = false
            }

            updatePomodoroBubbleVisuals()
            if (pomodoroRunning) {
                mainHandler.postDelayed(this, POMODORO_TICK_INTERVAL_MS)
            }
        }
    }

    private val speechAutoDismissRunnable = Runnable {
        removeSpeechBubble(clearPreviewIfIdle = true)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        owliMascotBitmap = loadOwliMascotBitmap()
        OwliSoundManager.preload(this)
        activeInstance = this
        isRunning = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ACTION_START
        if (action == ACTION_STOP) {
            Log.d(TAG, "StudyBubbleService stopping (ACTION_STOP).")
            saveBubbleEnabled(this, false)
            stopSelf()
            return START_NOT_STICKY
        }

        val overlayGranted = Settings.canDrawOverlays(this)
        if (!overlayGranted) {
            Log.w(
                TAG,
                "Cannot start StudyBubbleService (action=$action): overlay permission (SYSTEM_ALERT_WINDOW) is not granted.",
            )
            stopSelf()
            return START_NOT_STICKY
        }

        reloadStateFromPrefs()
        if (action == ACTION_START) {
            bubbleEnabled = true
            saveBubbleEnabled(this, true)
        }

        startForegroundNotification()
        Log.d(
            TAG,
            "Service started (action=$action): overlayGranted=$overlayGranted, " +
                "usageAccessGranted=${hasUsageAccessPermission(this)}, " +
                "bubbleEnabled=$bubbleEnabled, shieldEnabled=$shieldEnabled, " +
                "watchedPackages=$effectiveWatchedPackages, thresholdMinutes=$thresholdMinutes, " +
                "dueCards=${dueCards.size}, appInForeground=$isAppInForeground",
        )

        if (action == ACTION_REFRESH_DATA && !bubbleEnabled && !shieldEnabled && !previewOverride) {
            Log.d(TAG, "Neither bubble nor Doomscroll Shield is enabled; stopping service.")
            stopSelf()
            return START_NOT_STICKY
        }

        ensureBubbleVisible()
        updateDueCountBadge()
        restartPomodoroTicker()
        restartShieldPoller()

        when (action) {
            ACTION_REFRESH_DATA -> {
                if (quizOverlayView != null && !isAnimatingOverlay) {
                    renderQuizOverlay()
                }
                if (!bubbleEnabled && speechBubbleView == null && quizOverlayView == null && !previewOverride) {
                    hideBubbleImmediately()
                } else if (bubbleEnabled && !isAppInForeground) {
                    revealBubble(animate = false)
                }
            }
            ACTION_TRIGGER_TEST_NUDGE -> {
                previewOverride = true
                triggerShieldNudgeOnMainThread(DEFAULT_SPEECH_NUDGE_MESSAGE)
            }
            ACTION_START_SHIELD -> {
                if (!bubbleEnabled || isAppInForeground) {
                    hideBubbleImmediately()
                } else {
                    revealBubble(animate = false)
                }
            }
            else -> {
                if ((isAppInForeground || !bubbleEnabled) && !previewOverride) {
                    hideBubbleImmediately()
                } else {
                    revealBubble(animate = false)
                }
            }
        }

        return START_STICKY
    }

    override fun onDestroy() {
        Log.d(TAG, "StudyBubbleService destroyed.")
        mainHandler.removeCallbacks(shieldPollRunnable)
        mainHandler.removeCallbacks(pomodoroTickRunnable)
        mainHandler.removeCallbacks(speechAutoDismissRunnable)
        resetFocusGraceTracking()
        resetWatchedSessionTracking()
        cancelPendingBubbleReturn()
        removeSpeechBubble(clearPreviewIfIdle = false)
        removeQuizOverlay(clearPreviewIfIdle = false)
        removeBubbleView()
        owliMascotBitmap?.recycle()
        owliMascotBitmap = null
        if (activeInstance === this) {
            activeInstance = null
        }
        isRunning = false
        super.onDestroy()
    }

    private fun runOnMainThread(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    private fun handleForegroundStateChanged(inForeground: Boolean) {
        if (inForeground) {
            previewOverride = false
            resetFocusGraceTracking()
            resetWatchedSessionTracking()
            cancelPendingBubbleReturn()
            removeSpeechBubble(clearPreviewIfIdle = false)
            removeQuizOverlay(clearPreviewIfIdle = false)
            hideBubbleImmediately()
        } else {
            updatePomodoroBubbleVisuals()
            if (bubbleEnabled) {
                revealBubble(animate = true)
            } else {
                hideBubbleImmediately()
            }
            if (shieldEnabled && effectiveWatchedPackages.isNotEmpty()) {
                restartShieldPoller(initialDelayMs = 2_000L)
            }
        }
    }

    private fun cancelPendingBubbleReturn() {
        pendingBubbleReturnRunnable?.let { mainHandler.removeCallbacks(it) }
        pendingBubbleReturnRunnable = null
    }

    private fun hideBubbleImmediately() {
        cancelPendingBubbleReturn()
        val view = bubbleView ?: return
        view.animate().cancel()
        view.visibility = View.GONE
    }

    private fun revealBubble(animate: Boolean) {
        cancelPendingBubbleReturn()
        val view = bubbleView ?: return
        view.animate().cancel()
        if (!animate || view.visibility == View.VISIBLE) {
            view.visibility = View.VISIBLE
            view.alpha = 1f
            view.scaleX = 1f
            view.scaleY = 1f
            return
        }
        view.visibility = View.VISIBLE
        view.alpha = 0f
        view.scaleX = 0.72f
        view.scaleY = 0.72f
        view.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(220L)
            .setInterpolator(DecelerateInterpolator())
            .start()
    }

    private fun loadOwliMascotBitmap(): Bitmap? {
        return try {
            assets.open(OWLI_ASSET_PATH).use { stream ->
                BitmapFactory.decodeStream(stream)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun bindMascotImage(imageView: ImageView) {
        val mascot = owliMascotBitmap
        if (mascot != null && !mascot.isRecycled) {
            imageView.setImageBitmap(mascot)
            return
        }
        val fgId = resources.getIdentifier("ic_launcher_foreground", "mipmap", packageName)
        imageView.setImageResource(if (fgId != 0) fgId else R.mipmap.ic_launcher)
    }

    private fun startForegroundNotification() {
        createNotificationChannel()
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openPendingIntent = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        val stopIntent = Intent(this, StudyBubbleService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPendingIntent = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NOTIFICATION_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val notificationTitle = if (bubbleEnabled) {
            "Owli Study Bubble active"
        } else {
            "Owli Doomscroll Shield active"
        }
        val notificationText = if (bubbleEnabled) {
            "Tap the floating Owli bubble for quick flashcards."
        } else {
            "Watching selected apps to gently nudge you back to studying."
        }

        val notification = builder
            .setContentTitle(notificationTitle)
            .setContentText(notificationText)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setContentIntent(openPendingIntent)
            .addAction(
                Notification.Action.Builder(
                    null,
                    "Stop",
                    stopPendingIntent,
                ).build(),
            )
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            NOTIFICATION_CHANNEL_ID,
            "Owli Study Bubble",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Keeps the floating Owli flashcard bubble active."
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun reloadStateFromPrefs() {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        bubbleEnabled = prefs.getBoolean(KEY_BUBBLE_ENABLED, false)
        shieldEnabled = prefs.getBoolean(KEY_SHIELD_ENABLED, false)
        watchedPackages = prefs.getStringSet(KEY_SHIELD_PACKAGES, emptySet())?.toSet() ?: emptySet()
        effectiveWatchedPackages = expandWatchedPackageAliases(watchedPackages)
        thresholdMinutes = prefs.getInt(KEY_SHIELD_THRESHOLD_MINUTES, 15).coerceIn(1, 180)
        shieldArmedAtMs = prefs.getLong(KEY_SHIELD_ARMED_AT_MS, 0L)
        loggedMissingUsageAccess = false

        val rawJson = prefs.getString(KEY_DUE_CARDS_JSON, null)
        val parsed = mutableListOf<CachedFlashcard>()
        if (!rawJson.isNullOrBlank()) {
            try {
                val array = JSONArray(rawJson)
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    val deckId = obj.optString("deckId").trim()
                    val cardId = obj.optString("cardId").trim()
                    val front = obj.optString("front").trim()
                    val back = obj.optString("back").trim()
                    val deckTitle = obj.optString("deckTitle").trim().ifEmpty { "Study Deck" }
                    if (deckId.isNotEmpty() && cardId.isNotEmpty() && front.isNotEmpty()) {
                        parsed.add(
                            CachedFlashcard(
                                deckId = deckId,
                                deckTitle = deckTitle,
                                cardId = cardId,
                                front = front,
                                back = back,
                            ),
                        )
                    }
                }
            } catch (_: Exception) {
                // Keep empty list if malformed.
            }
        }
        dueCards = parsed
        if (currentCardIndex >= dueCards.size) {
            currentCardIndex = 0
        }

        pomodoroActive = prefs.getBoolean(KEY_POMODORO_ACTIVE, false)
        pomodoroRunning = prefs.getBoolean(KEY_POMODORO_RUNNING, false)
        pomodoroIsBreak = prefs.getBoolean(KEY_POMODORO_IS_BREAK, false)
        pomodoroRemainingSec = prefs.getInt(KEY_POMODORO_REMAINING_SEC, 0).coerceAtLeast(0)
        pomodoroTotalSec = prefs.getInt(KEY_POMODORO_TOTAL_SEC, 0).coerceAtLeast(0)
        pomodoroEndTimeMs = prefs.getLong(KEY_POMODORO_END_TIME_MS, 0L)

        val now = System.currentTimeMillis()
        if (pomodoroActive && pomodoroRunning && pomodoroEndTimeMs > 0L && pomodoroEndTimeMs <= now) {
            // Stale running deadline from an earlier session; treat as idle.
            pomodoroActive = false
            pomodoroRunning = false
            pomodoroRemainingSec = 0
        }
        if (!isFocusActiveNow(now)) {
            resetFocusGraceTracking()
        }
        if (!shieldEnabled || effectiveWatchedPackages.isEmpty()) {
            resetWatchedSessionTracking()
        }
    }

    private fun isFocusActiveNow(nowMs: Long): Boolean {
        if (!pomodoroActive || pomodoroIsBreak || !pomodoroRunning) return false
        return pomodoroEndTimeMs <= 0L || pomodoroEndTimeMs > nowMs
    }

    private fun isBreakActiveNow(nowMs: Long): Boolean {
        if (!pomodoroActive || !pomodoroIsBreak || !pomodoroRunning) return false
        return pomodoroEndTimeMs <= 0L || pomodoroEndTimeMs > nowMs
    }

    private fun resetFocusGraceTracking() {
        focusGraceStartMs = 0L
    }

    private fun resetWatchedSessionTracking() {
        watchedSessionCanonicalPackage = null
        watchedSessionStartMs = 0L
        lastLoggedForegroundPackage = null
    }

    private fun currentShieldPollIntervalMs(): Long {
        return if (isFocusActiveNow(System.currentTimeMillis())) {
            FOCUS_SHIELD_POLL_INTERVAL_MS
        } else {
            SHIELD_POLL_INTERVAL_MS
        }
    }

    private fun restartShieldPoller(initialDelayMs: Long = currentShieldPollIntervalMs()) {
        mainHandler.removeCallbacks(shieldPollRunnable)
        if (!shieldEnabled || effectiveWatchedPackages.isEmpty()) {
            resetFocusGraceTracking()
            resetWatchedSessionTracking()
            return
        }
        Log.d(
            TAG,
            "Shield poller armed: interval=${currentShieldPollIntervalMs()}ms, " +
                "initialDelay=${initialDelayMs}ms, threshold=${thresholdMinutes}m, " +
                "packages=$effectiveWatchedPackages",
        )
        mainHandler.postDelayed(shieldPollRunnable, initialDelayMs)
    }

    private fun restartPomodoroTicker() {
        mainHandler.removeCallbacks(pomodoroTickRunnable)
        breakPulsePhase = false
        updatePomodoroBubbleVisuals()
        if (pomodoroActive && pomodoroRunning) {
            mainHandler.postDelayed(pomodoroTickRunnable, POMODORO_TICK_INTERVAL_MS)
        }
    }

    private fun computeEffectiveRemainingSeconds(nowMs: Long): Int {
        if (!pomodoroActive) return 0
        if (pomodoroRunning && pomodoroEndTimeMs > 0L) {
            val diffMs = pomodoroEndTimeMs - nowMs
            if (diffMs <= 0L) return 0
            val sec = ((diffMs + 999L) / 1000L).toInt()
            return if (pomodoroTotalSec > 0) sec.coerceAtMost(pomodoroTotalSec) else sec
        }
        return pomodoroRemainingSec.coerceAtLeast(0)
    }

    private fun formatTimerText(seconds: Int): String {
        val safe = seconds.coerceAtLeast(0)
        val mins = safe / 60
        val secs = safe % 60
        return "%02d:%02d".format(mins, secs)
    }

    private fun updatePomodoroBubbleVisuals() {
        val orbContainer = orbContainerView
        val ring = pomodoroRingView
        val pill = pomodoroPillView

        if (!pomodoroActive) {
            // Idle: keep the floating Owli bubble looking identical to the standard gold-rim orb.
            (orbContainer?.background as? GradientDrawable)?.setStroke(
                dpf(2.5f),
                Color.parseColor("#F5B041"),
            )
            ring?.visibility = View.GONE
            pill?.visibility = View.GONE
            updateQuizPomodoroFooterVisuals()
            return
        }

        val now = System.currentTimeMillis()
        val remaining = computeEffectiveRemainingSeconds(now)
        val total = pomodoroTotalSec.coerceAtLeast(1)
        val progress = (remaining.toFloat() / total.toFloat()).coerceIn(0f, 1f)

        val focusGold = Color.parseColor("#F5B041")
        val breakAqua = Color.parseColor("#22D3EE")
        val accentColor = when {
            !pomodoroIsBreak -> focusGold
            remaining in 1..BREAK_FINAL_WARNING_SEC -> {
                val urgency = ((BREAK_FINAL_WARNING_SEC - remaining).toFloat() /
                    BREAK_FINAL_WARNING_SEC.toFloat()).coerceIn(0f, 1f)
                val pulseBoost = if (breakPulsePhase) 0.28f else 0f
                blendColors(breakAqua, focusGold, (0.30f + urgency * 0.55f + pulseBoost).coerceIn(0f, 1f))
            }
            else -> breakAqua
        }

        // Subdue the orb's static stroke while the live Pomodoro progress ring is active.
        (orbContainer?.background as? GradientDrawable)?.setStroke(
            dpf(1.5f),
            Color.argb(65, 255, 255, 255),
        )

        ring?.let {
            it.updateProgress(progress = progress, color = accentColor)
            it.visibility = View.VISIBLE
        }

        pill?.let {
            val formatted = formatTimerText(remaining)
            it.text = if (pomodoroRunning) formatted else "⏸ $formatted"
            (it.background as? GradientDrawable)?.setStroke(dpf(1.2f), accentColor)
            it.visibility = View.VISIBLE
        }

        updateQuizPomodoroFooterVisuals()
    }

    private fun updateQuizPomodoroFooterVisuals() {
        val statusText = quizPomodoroStatusTextView ?: return
        val dotView = quizPomodoroDotView
        val primaryBtn = quizPomodoroPrimaryBtnView
        val resetBtn = quizPomodoroResetBtnView

        if (!pomodoroActive) {
            dotView?.visibility = View.GONE
            statusText.text = "⏱ Pomodoro idle"
            statusText.setTextColor(Color.parseColor("#D9CCFA"))
            primaryBtn?.let { btn ->
                btn.text = "Start 25m"
                btn.setTextColor(Color.WHITE)
                btn.background = GradientDrawable(
                    GradientDrawable.Orientation.LEFT_RIGHT,
                    intArrayOf(
                        Color.parseColor("#8B3DFF"),
                        Color.parseColor("#6D28D9"),
                    ),
                ).apply {
                    cornerRadius = dp(999).toFloat()
                }
            }
            resetBtn?.visibility = View.GONE
            return
        }

        val now = System.currentTimeMillis()
        val remaining = computeEffectiveRemainingSeconds(now)
        val formatted = formatTimerText(remaining)
        val phaseLabel = if (pomodoroIsBreak) "Break" else "Focus"
        val accentColor = if (pomodoroIsBreak) {
            Color.parseColor("#22D3EE")
        } else {
            Color.parseColor("#F5B041")
        }

        dotView?.let { dot ->
            dot.visibility = View.VISIBLE
            (dot.background as? GradientDrawable)?.setColor(accentColor)
        }
        statusText.text = "$formatted • $phaseLabel"
        statusText.setTextColor(Color.WHITE)

        primaryBtn?.let { btn ->
            if (pomodoroRunning) {
                btn.text = "⏸ Pause"
                btn.setTextColor(Color.WHITE)
                btn.background = GradientDrawable().apply {
                    cornerRadius = dp(999).toFloat()
                    setColor(Color.argb(62, 255, 255, 255))
                    setStroke(dp(1), Color.argb(95, 255, 255, 255))
                }
            } else {
                btn.text = "▶ Resume"
                btn.setTextColor(Color.WHITE)
                btn.background = GradientDrawable(
                    GradientDrawable.Orientation.LEFT_RIGHT,
                    intArrayOf(
                        Color.parseColor("#8B3DFF"),
                        Color.parseColor("#6D28D9"),
                    ),
                ).apply {
                    cornerRadius = dp(999).toFloat()
                }
            }
        }
        resetBtn?.visibility = View.VISIBLE
    }

    private fun handleNativePomodoroPrimaryAction() {
        val now = System.currentTimeMillis()
        if (!pomodoroActive) {
            val totalSec = DEFAULT_FOCUS_MINUTES * 60
            pomodoroActive = true
            pomodoroRunning = true
            pomodoroIsBreak = false
            pomodoroTotalSec = totalSec
            pomodoroRemainingSec = totalSec
            pomodoroEndTimeMs = now + totalSec * 1000L
        } else if (pomodoroRunning) {
            val remaining = computeEffectiveRemainingSeconds(now)
            if (remaining <= 0) {
                val totalSec = DEFAULT_FOCUS_MINUTES * 60
                pomodoroActive = false
                pomodoroRunning = false
                pomodoroIsBreak = false
                pomodoroTotalSec = totalSec
                pomodoroRemainingSec = totalSec
                pomodoroEndTimeMs = 0L
            } else {
                pomodoroActive = true
                pomodoroRunning = false
                pomodoroRemainingSec = remaining
                pomodoroEndTimeMs = 0L
            }
        } else {
            val totalSec = if (pomodoroTotalSec > 0) pomodoroTotalSec else DEFAULT_FOCUS_MINUTES * 60
            val remaining = if (pomodoroRemainingSec > 0) pomodoroRemainingSec else totalSec
            pomodoroActive = true
            pomodoroRunning = true
            pomodoroTotalSec = totalSec
            pomodoroRemainingSec = remaining
            pomodoroEndTimeMs = now + remaining * 1000L
        }
        commitNativePomodoroAction()
    }

    private fun handleNativePomodoroResetAction() {
        val totalSec = DEFAULT_FOCUS_MINUTES * 60
        pomodoroActive = false
        pomodoroRunning = false
        pomodoroIsBreak = false
        pomodoroTotalSec = totalSec
        pomodoroRemainingSec = totalSec
        pomodoroEndTimeMs = 0L
        resetFocusGraceTracking()
        commitNativePomodoroAction()
    }

    private fun commitNativePomodoroAction() {
        val nextEndTimeMs = if (pomodoroRunning) pomodoroEndTimeMs else null
        savePomodoroState(
            context = this,
            isActive = pomodoroActive,
            isRunning = pomodoroRunning,
            isBreak = pomodoroIsBreak,
            remainingSeconds = pomodoroRemainingSec,
            totalSeconds = pomodoroTotalSec,
            endTimeMs = nextEndTimeMs,
            markPendingSync = true,
        )
        PomodoroNotificationManager.updateFromState(
            context = this,
            isActive = pomodoroActive,
            isRunning = pomodoroRunning,
            isBreak = pomodoroIsBreak,
            remainingSeconds = pomodoroRemainingSec,
            totalSeconds = pomodoroTotalSec,
            endTimeMs = nextEndTimeMs,
        )
        restartPomodoroTicker()
        restartShieldPoller()
        pomodoroActionListener?.invoke()
    }

    private fun handleBreakFinished(nowMs: Long) {
        if (isAppInForeground) return
        if (!shieldEnabled || effectiveWatchedPackages.isEmpty()) return
        if (quizOverlayView != null || isAnimatingOverlay) return
        if (!hasUsageAccessPermission(this)) return

        val usageStatsManager =
            getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager ?: return
        val foregroundPackage = detectCurrentForegroundPackage(usageStatsManager, nowMs)
            ?: return
        if (canonicalWatchedPackage(foregroundPackage) == null) return

        Log.d(TAG, "Break finished while in watched app $foregroundPackage; triggering Break Over nudge.")
        triggerShieldNudgeOnMainThread(BREAK_OVER_SPEECH_NUDGE_MESSAGE, playHootSound = false)
    }

    private fun ensureBubbleVisible() {
        if (bubbleView != null) return
        if (!Settings.canDrawOverlays(this)) {
            Log.w(TAG, "ensureBubbleVisible skipped: SYSTEM_ALERT_WINDOW permission not granted.")
            return
        }

        val orbSizePx = dp(64)
        val orbAreaSizePx = dp(72)
        val metrics = resources.displayMetrics
        val marginPx = dp(10)

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (metrics.widthPixels - orbAreaSizePx - marginPx).coerceAtLeast(marginPx)
            y = (metrics.heightPixels * 0.28f).toInt().coerceAtLeast(dp(48))
        }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            clipChildren = false
            clipToPadding = false
            visibility = if ((isAppInForeground || !bubbleEnabled) && !previewOverride) {
                View.GONE
            } else {
                View.VISIBLE
            }
        }

        val orbArea = FrameLayout(this).apply {
            clipChildren = false
            clipToPadding = false
        }

        // Polished 64dp Cosmic Purple gradient orb with 2.5dp luminous gold rim
        val orbContainer = FrameLayout(this).apply {
            background = GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(
                    Color.parseColor("#8B3DFF"),
                    Color.parseColor("#4A269B"),
                    Color.parseColor("#2B1760"),
                ),
            ).apply {
                shape = GradientDrawable.OVAL
                setStroke(dpf(2.5f), Color.parseColor("#F5B041"))
            }
            elevation = dp(8).toFloat()
            val inset = dpf(2.5f)
            setPadding(inset, inset, inset, inset)
        }
        orbContainerView = orbContainer

        val iconView = ImageView(this).apply {
            bindMascotImage(this)
            scaleType = ImageView.ScaleType.CENTER_CROP
            clipToOutline = true
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setOval(0, 0, view.width, view.height)
                }
            }
        }
        orbContainer.addView(
            iconView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )

        orbArea.addView(
            orbContainer,
            FrameLayout.LayoutParams(orbSizePx, orbSizePx, Gravity.BOTTOM or Gravity.START).apply {
                marginStart = dp(2)
                bottomMargin = dp(2)
            },
        )

        // Live Pomodoro circular progress arc overlaid cleanly on the 64dp orb rim
        val ringView = PomodoroRingView(this).apply {
            elevation = dp(9).toFloat()
            visibility = View.GONE
        }
        pomodoroRingView = ringView
        orbArea.addView(
            ringView,
            FrameLayout.LayoutParams(orbSizePx, orbSizePx, Gravity.BOTTOM or Gravity.START).apply {
                marginStart = dp(2)
                bottomMargin = dp(2)
            },
        )

        // Compact warm-gold due-card count badge at top-right
        val badge = TextView(this).apply {
            gravity = Gravity.CENTER
            setTextColor(Color.parseColor("#241152"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setTypeface(null, Typeface.BOLD)
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(Color.parseColor("#F5B041"))
                setStroke(dpf(1.5f), Color.parseColor("#2B1760"))
            }
            elevation = dp(10).toFloat()
            minWidth = dp(22)
            setPadding(dp(5), 0, dp(5), 0)
            visibility = View.GONE
        }
        orbArea.addView(
            badge,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                dp(22),
                Gravity.TOP or Gravity.END,
            ).apply {
                topMargin = dp(1)
                marginEnd = dp(1)
            },
        )
        dueBadgeView = badge

        root.addView(
            orbArea,
            LinearLayout.LayoutParams(orbAreaSizePx, orbAreaSizePx),
        )

        // Compact dark cosmic countdown pill tucked directly beneath the orb when Pomodoro is active
        val timerPill = TextView(this).apply {
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
            setTypeface(null, Typeface.BOLD)
            maxLines = 1
            includeFontPadding = false
            fontFeatureSettings = "tnum"
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(Color.argb(235, 34, 15, 78))
                setStroke(dpf(1.2f), Color.parseColor("#F5B041"))
            }
            elevation = dp(8).toFloat()
            setPadding(dp(7), dp(2), dp(7), dp(2))
            visibility = View.GONE
        }
        pomodoroPillView = timerPill
        root.addView(
            timerPill,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(4)
            },
        )

        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop
        var initialX = 0
        var initialY = 0
        var initialTouchX = 0f
        var initialTouchY = 0f
        var isDragging = false

        root.setOnTouchListener { _, event ->
            val currentParams = bubbleParams ?: return@setOnTouchListener false
            if (isAnimatingOverlay) return@setOnTouchListener true
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    initialX = currentParams.x
                    initialY = currentParams.y
                    initialTouchX = event.rawX
                    initialTouchY = event.rawY
                    isDragging = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - initialTouchX).toInt()
                    val dy = (event.rawY - initialTouchY).toInt()
                    if (!isDragging && (abs(dx) > touchSlop || abs(dy) > touchSlop)) {
                        isDragging = true
                        removeSpeechBubble(clearPreviewIfIdle = false)
                    }
                    if (isDragging) {
                        val screenW = resources.displayMetrics.widthPixels
                        val screenH = resources.displayMetrics.heightPixels
                        val currentW = root.width.takeIf { it > 0 } ?: orbAreaSizePx
                        val currentH = root.height.takeIf { it > 0 } ?: orbAreaSizePx
                        currentParams.x = (initialX + dx).coerceIn(0, (screenW - currentW).coerceAtLeast(0))
                        currentParams.y = (initialY + dy).coerceIn(
                            dp(24),
                            (screenH - currentH - dp(48)).coerceAtLeast(dp(24)),
                        )
                        try {
                            windowManager.updateViewLayout(root, currentParams)
                        } catch (_: Exception) {
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!isDragging) {
                        if (isAnimatingOverlay) return@setOnTouchListener true
                        val hadSpeech = speechBubbleView != null
                        removeSpeechBubble(clearPreviewIfIdle = false)
                        if (hadSpeech) {
                            activeNudgeBanner = DEFAULT_QUIZ_NUDGE_MESSAGE
                            reloadStateFromPrefs()
                            isCardFlipped = false
                            showQuizOverlay()
                        } else {
                            activeNudgeBanner = null
                            toggleQuizOverlay()
                        }
                    } else {
                        val currentW = root.width.takeIf { it > 0 } ?: orbAreaSizePx
                        snapBubbleToEdge(root, currentParams, currentW)
                    }
                    true
                }
                else -> false
            }
        }

        bubbleView = root
        bubbleParams = params
        runOnMainThread {
            if (!Settings.canDrawOverlays(this)) {
                Log.w(TAG, "bubbleView addView aborted: overlay permission revoked.")
                bubbleView = null
                orbContainerView = null
                pomodoroRingView = null
                pomodoroPillView = null
                bubbleParams = null
                dueBadgeView = null
                return@runOnMainThread
            }
            try {
                windowManager.addView(root, params)
                Log.d(
                    TAG,
                    "windowManager.addView succeeded for bubbleView (x=${params.x}, y=${params.y}, visible=${root.visibility == View.VISIBLE}).",
                )
            } catch (error: Exception) {
                Log.e(TAG, "windowManager.addView failed for bubbleView", error)
                bubbleView = null
                orbContainerView = null
                pomodoroRingView = null
                pomodoroPillView = null
                bubbleParams = null
                dueBadgeView = null
            }
        }
    }

    private fun updateDueCountBadge() {
        val badge = dueBadgeView ?: return
        val count = dueCards.size
        if (count <= 0) {
            badge.visibility = View.GONE
        } else {
            badge.text = if (count > 99) "99+" else count.toString()
            badge.visibility = View.VISIBLE
        }
    }

    private fun snapBubbleToEdge(
        view: View,
        params: WindowManager.LayoutParams,
        windowSizePx: Int,
    ) {
        val screenW = resources.displayMetrics.widthPixels
        val marginPx = dp(10)
        val centerX = params.x + (windowSizePx / 2)
        val targetX = if (centerX < screenW / 2) {
            marginPx
        } else {
            screenW - windowSizePx - marginPx
        }

        val animator = ValueAnimator.ofInt(params.x, targetX).apply {
            duration = 220L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                params.x = anim.animatedValue as Int
                try {
                    if (bubbleView != null) {
                        windowManager.updateViewLayout(view, params)
                    }
                } catch (_: Exception) {
                }
            }
        }
        animator.start()
    }

    // -------------------------------------------------------------------------
    // Cosmic Speech-Bubble Tooltip Nudge (anchored to the Owli bubble)
    // -------------------------------------------------------------------------

    private fun triggerShieldNudgeOnMainThread(
        message: String,
        playHootSound: Boolean = true,
    ) {
        mainHandler.post {
            if (!Settings.canDrawOverlays(this)) {
                Log.w(TAG, "Cannot render Doomscroll Shield overlay: overlay permission missing.")
                return@post
            }
            ensureBubbleVisible()
            revealBubble(animate = true)
            showSpeechBubble(message, playHootSound = playHootSound)
        }
    }

    private fun showSpeechBubble(message: String, playHootSound: Boolean = true) {
        runOnMainThread {
            if (!Settings.canDrawOverlays(this)) {
                Log.w(TAG, "showSpeechBubble aborted: overlay permission missing.")
                return@runOnMainThread
            }
            removeSpeechBubble(clearPreviewIfIdle = false)
            if (bubbleParams == null) {
                ensureBubbleVisible()
            }
            val anchor = bubbleParams ?: run {
                Log.w(TAG, "showSpeechBubble aborted: bubbleParams unavailable.")
                return@runOnMainThread
            }
            val metrics = resources.displayMetrics
            val screenW = metrics.widthPixels
            val screenH = metrics.heightPixels
            val bubbleWindowPx = bubbleView?.width?.takeIf { it > 0 } ?: dp(76)
            val isDockedRight = (anchor.x + bubbleWindowPx / 2) >= (screenW / 2)

            val maxAvailableWidth = (screenW - bubbleWindowPx - dp(20)).coerceAtLeast(dp(180))
            val tooltipWidth = min(dp(244), maxAvailableWidth).coerceAtLeast(dp(180))
            val targetX = if (isDockedRight) {
                (anchor.x - tooltipWidth - dp(2)).coerceAtLeast(dp(8))
            } else {
                (anchor.x + bubbleWindowPx + dp(2)).coerceAtMost((screenW - tooltipWidth - dp(8)).coerceAtLeast(dp(8)))
            }
            val maxY = (screenH - dp(128)).coerceAtLeast(dp(28))
            val targetY = (anchor.y + dp(2)).coerceIn(dp(28), maxY)

            val params = WindowManager.LayoutParams(
                tooltipWidth,
                WindowManager.LayoutParams.WRAP_CONTENT,
                overlayWindowType(),
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                x = targetX
                y = targetY
            }

            val container = object : LinearLayout(this) {
                override fun dispatchKeyEvent(event: KeyEvent): Boolean {
                    if (event.keyCode == KeyEvent.KEYCODE_BACK && event.action == KeyEvent.ACTION_UP) {
                        removeSpeechBubble(clearPreviewIfIdle = true)
                        return true
                    }
                    return super.dispatchKeyEvent(event)
                }
            }.apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                clipChildren = false
                clipToPadding = false
            }

            val openQuizAction: () -> Unit = {
                if (!isAnimatingOverlay) {
                    removeSpeechBubble(clearPreviewIfIdle = false)
                    activeNudgeBanner = DEFAULT_QUIZ_NUDGE_MESSAGE
                    reloadStateFromPrefs()
                    isCardFlipped = false
                    showQuizOverlay()
                }
            }

            val pointerView = TrianglePointerView(this, pointsRight = isDockedRight).apply {
                elevation = dp(8).toFloat()
                translationX = if (isDockedRight) -dpf(1.5f).toFloat() else dpf(1.5f).toFloat()
            }
            val pointerLp = LinearLayout.LayoutParams(dp(10), dp(18))

            val bubbleCard = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                background = GradientDrawable(
                    GradientDrawable.Orientation.TOP_BOTTOM,
                    intArrayOf(
                        Color.parseColor("#FFFDF7"),
                        Color.parseColor("#FEF3D6"),
                    ),
                ).apply {
                    cornerRadius = dp(18).toFloat()
                    setStroke(dpf(1.5f), Color.parseColor("#F5B041"))
                }
                elevation = dp(8).toFloat()
                setPadding(dp(12), dp(10), dp(10), dp(10))
                isClickable = true
                isFocusable = true
                setOnClickListener { openQuizAction() }
            }

            val topRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.TOP
            }

            val messageView = TextView(this).apply {
                text = message
                setTextColor(Color.parseColor("#241152"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                setTypeface(null, Typeface.BOLD)
                setLineSpacing(0f, 1.15f)
            }
            topRow.addView(
                messageView,
                LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = dp(6)
                },
            )

            val dismissBtn = TextView(this).apply {
                text = "✕"
                gravity = Gravity.CENTER
                setTextColor(Color.parseColor("#6E4508"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                setTypeface(null, Typeface.BOLD)
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.argb(52, 245, 176, 65))
                }
                isClickable = true
                isFocusable = true
                setOnClickListener {
                    removeSpeechBubble(clearPreviewIfIdle = true)
                }
            }
            topRow.addView(dismissBtn, LinearLayout.LayoutParams(dp(24), dp(24)))
            bubbleCard.addView(
                topRow,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ),
            )

            val footerRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(0, dp(8), 0, 0)
            }
            val reviewPill = TextView(this).apply {
                text = if (dueCards.isNotEmpty()) "Review" else "Open Owli"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                setTypeface(null, Typeface.BOLD)
                background = GradientDrawable(
                    GradientDrawable.Orientation.LEFT_RIGHT,
                    intArrayOf(
                        Color.parseColor("#8B3DFF"),
                        Color.parseColor("#6D28D9"),
                    ),
                ).apply {
                    cornerRadius = dp(999).toFloat()
                }
                setPadding(dp(10), dp(5), dp(10), dp(5))
                isClickable = true
                isFocusable = true
                setOnClickListener { openQuizAction() }
            }
            footerRow.addView(reviewPill)

            val hintLabel = TextView(this).apply {
                text = if (dueCards.isNotEmpty()) "${dueCards.size} due ready" else "Focus nudge"
                setTextColor(Color.parseColor("#6E4508"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                setTypeface(null, Typeface.BOLD)
                setPadding(dp(8), 0, 0, 0)
            }
            footerRow.addView(hintLabel)
            bubbleCard.addView(footerRow)

            val cardLp = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            if (isDockedRight) {
                container.addView(bubbleCard, cardLp)
                container.addView(pointerView, pointerLp)
            } else {
                container.addView(pointerView, pointerLp)
                container.addView(bubbleCard, cardLp)
            }

            // Slide & scale out from the Owli bubble
            container.pivotX = if (isDockedRight) tooltipWidth.toFloat() else 0f
            container.pivotY = dp(24).toFloat()
            container.alpha = 0f
            container.scaleX = 0.72f
            container.scaleY = 0.72f
            container.translationX = if (isDockedRight) dp(14).toFloat() else -dp(14).toFloat()

            speechBubbleView = container
            try {
                windowManager.addView(container, params)
                Log.d(
                    TAG,
                    "windowManager.addView succeeded for shield popup (width=$tooltipWidth, x=$targetX, y=$targetY, type=${params.type}, flags=${params.flags}).",
                )
                if (playHootSound) {
                    OwliSoundManager.play(this, OwliSoundManager.SOUND_HOOT)
                }
                container.animate()
                    .alpha(1f)
                    .scaleX(1f)
                    .scaleY(1f)
                    .translationX(0f)
                    .setDuration(220L)
                    .setInterpolator(OvershootInterpolator(1.08f))
                    .start()
                mainHandler.removeCallbacks(speechAutoDismissRunnable)
                mainHandler.postDelayed(speechAutoDismissRunnable, SPEECH_AUTO_DISMISS_MS)
            } catch (error: Exception) {
                Log.e(TAG, "windowManager.addView failed for shield popup", error)
                speechBubbleView = null
            }
        }
    }

    private fun removeSpeechBubble(clearPreviewIfIdle: Boolean) {
        runOnMainThread {
            mainHandler.removeCallbacks(speechAutoDismissRunnable)
            val view = speechBubbleView
            speechBubbleView = null
            if (view != null) {
                view.animate().cancel()
                try {
                    windowManager.removeView(view)
                } catch (error: Exception) {
                    Log.w(TAG, "windowManager.removeView failed for shield popup: ${error.message}")
                }
            }
            if (clearPreviewIfIdle && quizOverlayView == null) {
                if (previewOverride && isAppInForeground) {
                    previewOverride = false
                    hideBubbleImmediately()
                } else if (!bubbleEnabled) {
                    previewOverride = false
                    hideBubbleImmediately()
                }
            }
        }
    }

    // -------------------------------------------------------------------------
    // Redesigned CosmicCard Flashcard Quiz Overlay
    // -------------------------------------------------------------------------

    private fun toggleQuizOverlay() {
        if (isAnimatingOverlay) return
        if (quizOverlayView != null) {
            dismissQuizOverlayAnimated()
        } else {
            reloadStateFromPrefs()
            isCardFlipped = false
            isFlipping = false
            isSwipingOut = false
            showQuizOverlay()
        }
    }

    private fun getBubbleScreenCenter(): Pair<Float, Float> {
        val targetView = orbContainerView?.takeIf { it.isAttachedToWindow && it.width > 0 && it.height > 0 }
            ?: bubbleView
        val params = bubbleParams
        val fallbackSize = dp(72).toFloat()
        if (targetView != null && targetView.isAttachedToWindow && targetView.width > 0 && targetView.height > 0) {
            val loc = IntArray(2)
            targetView.getLocationOnScreen(loc)
            val centerX = loc[0] + (targetView.width * targetView.scaleX) / 2f
            val centerY = loc[1] + (targetView.height * targetView.scaleY) / 2f
            return centerX to centerY
        }
        if (params != null) {
            val w = if (targetView != null && targetView.width > 0) targetView.width.toFloat() else fallbackSize
            val h = if (targetView != null && targetView.height > 0) targetView.height.toFloat() else fallbackSize
            return (params.x + w / 2f) to (params.y + h / 2f)
        }
        val metrics = resources.displayMetrics
        return (metrics.widthPixels / 2f) to (metrics.heightPixels / 2f)
    }

    private fun showQuizOverlay() {
        if (isAnimatingOverlay) return
        if (!Settings.canDrawOverlays(this)) {
            Log.w(TAG, "showQuizOverlay aborted: overlay permission missing.")
            return
        }
        removeSpeechBubble(clearPreviewIfIdle = false)
        if (quizOverlayView != null) {
            renderQuizOverlay()
            return
        }

        isAnimatingOverlay = true
        cancelPendingBubbleReturn()
        OwliSoundManager.play(this, OwliSoundManager.SOUND_HOOT)

        val (bubbleCenterX, bubbleCenterY) = getBubbleScreenCenter()

        // Shrink and dissolve the floating Owli bubble before/as the card expands out of it.
        val bubble = bubbleView
        if (bubble != null && bubble.visibility == View.VISIBLE) {
            bubble.animate().cancel()
            bubble.animate()
                .scaleX(0.65f)
                .scaleY(0.65f)
                .alpha(0f)
                .setDuration(110L)
                .setInterpolator(AccelerateInterpolator())
                .withEndAction {
                    if (quizOverlayView != null) {
                        bubble.visibility = View.INVISIBLE
                    }
                }
                .start()
        }

        val screenW = resources.displayMetrics.widthPixels
        val cardWidth = min(screenW - dp(32), dp(348)).coerceAtLeast(dp(260))

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }

        val overlayRoot = object : FrameLayout(this) {
            override fun dispatchKeyEvent(event: KeyEvent): Boolean {
                if (event.keyCode == KeyEvent.KEYCODE_BACK && event.action == KeyEvent.ACTION_UP) {
                    activeNudgeBanner = null
                    dismissQuizOverlayAnimated()
                    return true
                }
                return super.dispatchKeyEvent(event)
            }
        }.apply {
            clipChildren = false
            clipToPadding = false
        }

        val scrimView = View(this).apply {
            setBackgroundColor(Color.argb(128, 12, 6, 30))
            alpha = 0f
            setOnClickListener {
                activeNudgeBanner = null
                dismissQuizOverlayAnimated()
            }
        }
        overlayRoot.addView(
            scrimView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )

        val shell = FrameLayout(this).apply {
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(
                    Color.parseColor("#3B2378"),
                    Color.parseColor("#1E0F47"),
                ),
            ).apply {
                cornerRadius = dp(26).toFloat()
                setStroke(dpf(1.5f), Color.argb(185, 159, 95, 243))
            }
            elevation = dp(14).toFloat()
            clipChildren = false
            clipToPadding = false
            isClickable = true
            isFocusable = true
        }

        // Subtle top-right star/sparkle accent inside the Cosmic shell
        val sparkleAccent = CosmicSparkleAccentView(this)
        shell.addView(
            sparkleAccent,
            FrameLayout.LayoutParams(dp(72), dp(48), Gravity.TOP or Gravity.END),
        )

        val contentColumn = LinearLayout(this).apply {
            id = QUIZ_CONTENT_VIEW_ID
            orientation = LinearLayout.VERTICAL
            clipChildren = false
            clipToPadding = false
            val pad = dp(18)
            setPadding(pad, pad, pad, pad)
        }
        shell.addView(
            contentColumn,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        overlayRoot.addView(
            shell,
            FrameLayout.LayoutParams(
                cardWidth,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            ),
        )

        quizOverlayView = overlayRoot
        quizScrimView = scrimView
        quizCardShellView = shell
        quizContentView = contentColumn
        renderQuizOverlay()

        shell.alpha = 0f
        contentColumn.alpha = 0f
        try {
            windowManager.addView(overlayRoot, params)
            Log.d(
                TAG,
                "windowManager.addView succeeded for quizOverlayView (cardWidth=$cardWidth, type=${params.type}, flags=${params.flags}).",
            )
        } catch (error: Exception) {
            Log.e(TAG, "windowManager.addView failed for quizOverlayView", error)
            quizOverlayView = null
            quizScrimView = null
            quizCardShellView = null
            quizContentView = null
            quizCardFaceView = null
            isAnimatingOverlay = false
            if (bubbleEnabled && !isAppInForeground) {
                revealBubble(animate = false)
            } else {
                hideBubbleImmediately()
            }
            return
        }

        shell.viewTreeObserver.addOnPreDrawListener(
            object : ViewTreeObserver.OnPreDrawListener {
                override fun onPreDraw(): Boolean {
                    if (shell.viewTreeObserver.isAlive) {
                        shell.viewTreeObserver.removeOnPreDrawListener(this)
                    }
                    if (quizOverlayView !== overlayRoot) {
                        return true
                    }

                    val metrics = resources.displayMetrics
                    val cardCenterX: Float
                    val cardCenterY: Float
                    if (shell.width > 0 && shell.height > 0) {
                        val cardLoc = IntArray(2)
                        shell.getLocationOnScreen(cardLoc)
                        cardCenterX = cardLoc[0] + shell.width / 2f
                        cardCenterY = cardLoc[1] + shell.height / 2f
                        shell.pivotX = shell.width / 2f
                        shell.pivotY = shell.height / 2f
                    } else {
                        cardCenterX = metrics.widthPixels / 2f
                        cardCenterY = metrics.heightPixels / 2f
                    }

                    shell.translationX = bubbleCenterX - cardCenterX
                    shell.translationY = bubbleCenterY - cardCenterY
                    shell.scaleX = 0.22f
                    shell.scaleY = 0.22f
                    shell.alpha = 0f

                    scrimView.animate()
                        .alpha(1f)
                        .setDuration(220L)
                        .setInterpolator(DecelerateInterpolator())
                        .start()

                    shell.animate()
                        .translationX(0f)
                        .translationY(0f)
                        .scaleX(1f)
                        .scaleY(1f)
                        .alpha(1f)
                        .setDuration(260L)
                        .setInterpolator(PathInterpolator(0.2f, 0.9f, 0.25f, 1.05f))
                        .withEndAction {
                            if (quizOverlayView === overlayRoot) {
                                isAnimatingOverlay = false
                            }
                        }
                        .start()

                    contentColumn.alpha = 0f
                    contentColumn.animate()
                        .alpha(1f)
                        .setStartDelay(70L)
                        .setDuration(160L)
                        .setInterpolator(DecelerateInterpolator())
                        .start()

                    return true
                }
            },
        )
    }

    private fun dismissQuizOverlayAnimated() {
        if (isAnimatingOverlay) return
        val overlayRoot = quizOverlayView ?: return
        val shell = quizCardShellView
        if (shell == null) {
            removeQuizOverlay(clearPreviewIfIdle = true)
            return
        }

        isAnimatingOverlay = true
        cancelPendingBubbleReturn()
        quizCardFaceView?.animate()?.cancel()
        isFlipping = false
        isSwipingOut = false

        val scrimView = quizScrimView
        val contentColumn = quizContentView
        shell.animate().cancel()
        scrimView?.animate()?.cancel()
        contentColumn?.animate()?.cancel()

        val (bubbleCenterX, bubbleCenterY) = getBubbleScreenCenter()
        val metrics = resources.displayMetrics
        val cardCenterX: Float
        val cardCenterY: Float
        if (shell.width > 0 && shell.height > 0) {
            val cardLoc = IntArray(2)
            shell.getLocationOnScreen(cardLoc)
            cardCenterX = cardLoc[0] + shell.width / 2f
            cardCenterY = cardLoc[1] + shell.height / 2f
            shell.pivotX = shell.width / 2f
            shell.pivotY = shell.height / 2f
        } else {
            cardCenterX = metrics.widthPixels / 2f
            cardCenterY = metrics.heightPixels / 2f
        }

        val deltaX = bubbleCenterX - cardCenterX
        val deltaY = bubbleCenterY - cardCenterY

        contentColumn?.animate()
            ?.alpha(0f)
            ?.setStartDelay(0L)
            ?.setDuration(100L)
            ?.setInterpolator(AccelerateInterpolator())
            ?.start()

        scrimView?.animate()
            ?.alpha(0f)
            ?.setDuration(180L)
            ?.setInterpolator(AccelerateInterpolator())
            ?.start()

        val returnRunnable = Runnable {
            pendingBubbleReturnRunnable = null
            val bubble = bubbleView
            if (bubble != null && bubbleEnabled && !isAppInForeground) {
                bubble.animate().cancel()
                bubble.visibility = View.VISIBLE
                bubble.alpha = 0f
                bubble.scaleX = 0.72f
                bubble.scaleY = 0.72f
                bubble.animate()
                    .alpha(1f)
                    .scaleX(1.06f)
                    .scaleY(1.06f)
                    .setDuration(115L)
                    .setInterpolator(DecelerateInterpolator())
                    .withEndAction {
                        if (bubbleView === bubble && bubble.visibility == View.VISIBLE) {
                            bubble.animate()
                                .scaleX(1f)
                                .scaleY(1f)
                                .setDuration(65L)
                                .setInterpolator(DecelerateInterpolator())
                                .start()
                        }
                    }
                    .start()
            }
        }
        pendingBubbleReturnRunnable = returnRunnable
        mainHandler.postDelayed(returnRunnable, 120L)

        shell.animate()
            .translationX(deltaX)
            .translationY(deltaY)
            .scaleX(0.22f)
            .scaleY(0.22f)
            .alpha(0f)
            .setDuration(200L)
            .setInterpolator(AccelerateInterpolator(1.3f))
            .withEndAction {
                if (quizOverlayView === overlayRoot) {
                    quizOverlayView = null
                    quizScrimView = null
                    quizCardShellView = null
                    quizContentView = null
                    quizCardFaceView = null
                    clearQuizPomodoroFooterRefs()
                    isFlipping = false
                    isSwipingOut = false
                    try {
                        windowManager.removeView(overlayRoot)
                    } catch (error: Exception) {
                        Log.w(TAG, "windowManager.removeView failed for quizOverlayView: ${error.message}")
                    }
                }
                isAnimatingOverlay = false
                if (speechBubbleView == null && (!bubbleEnabled || (previewOverride && isAppInForeground))) {
                    previewOverride = false
                    hideBubbleImmediately()
                }
            }
            .start()
    }

    private fun clearQuizPomodoroFooterRefs() {
        quizPomodoroFooterView = null
        quizPomodoroDotView = null
        quizPomodoroStatusTextView = null
        quizPomodoroPrimaryBtnView = null
        quizPomodoroResetBtnView = null
    }

    private fun renderQuizOverlay() {
        val root = quizContentView
            ?: quizCardShellView?.findViewById(QUIZ_CONTENT_VIEW_ID)
            ?: return
        root.removeAllViews()
        quizCardFaceView = null
        clearQuizPomodoroFooterRefs()

        val nudge = activeNudgeBanner
        if (!nudge.isNullOrBlank()) {
            val banner = TextView(this).apply {
                text = nudge
                setTextColor(Color.parseColor("#6E4508"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                setTypeface(null, Typeface.BOLD)
                background = GradientDrawable().apply {
                    cornerRadius = dp(14).toFloat()
                    setColor(Color.parseColor("#FEF3D6"))
                    setStroke(dp(1), Color.argb(120, 245, 176, 65))
                }
                setPadding(dp(12), dp(7), dp(12), dp(7))
            }
            root.addView(
                banner,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { bottomMargin = dp(12) },
            )
        }

        val currentCard = dueCards.getOrNull(currentCardIndex)

        // Header Row: 28dp Owli avatar + Deck Title + translucent lavender counter pill + ✕
        val headerRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }

        val avatarFrame = FrameLayout(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#4A269B"))
                setStroke(dpf(1.5f), Color.parseColor("#F5B041"))
            }
            val pad = dpf(1.5f)
            setPadding(pad, pad, pad, pad)
        }
        val avatarImage = ImageView(this).apply {
            bindMascotImage(this)
            scaleType = ImageView.ScaleType.CENTER_CROP
            clipToOutline = true
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setOval(0, 0, view.width, view.height)
                }
            }
        }
        avatarFrame.addView(
            avatarImage,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )
        headerRow.addView(
            avatarFrame,
            LinearLayout.LayoutParams(dp(28), dp(28)).apply { marginEnd = dp(10) },
        )

        val deckTitleView = TextView(this).apply {
            text = currentCard?.deckTitle ?: "Owli Study Bubble"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15.5f)
            setTypeface(null, Typeface.BOLD)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        headerRow.addView(
            deckTitleView,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )

        if (dueCards.isNotEmpty()) {
            val counterPill = TextView(this).apply {
                text = "${currentCardIndex + 1} / ${dueCards.size}"
                setTextColor(Color.parseColor("#F4EFFD"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
                setTypeface(null, Typeface.BOLD)
                background = GradientDrawable().apply {
                    cornerRadius = dp(999).toFloat()
                    setColor(Color.argb(60, 226, 212, 255))
                }
                setPadding(dp(10), dp(4), dp(10), dp(4))
            }
            headerRow.addView(
                counterPill,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    marginStart = dp(6)
                    marginEnd = dp(8)
                },
            )
        }

        val closeBtn = TextView(this).apply {
            text = "✕"
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setTypeface(null, Typeface.BOLD)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.argb(85, 159, 95, 243))
            }
            setOnClickListener {
                activeNudgeBanner = null
                dismissQuizOverlayAnimated()
            }
        }
        headerRow.addView(closeBtn, LinearLayout.LayoutParams(dp(30), dp(30)))
        root.addView(
            headerRow,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = dp(14) },
        )

        // Stacked Flashcard Surface: LayerDrawable (lavender back-plate + white card face)
        // directly on a WRAP_CONTENT container so the WindowManager overlay never stretches.
        if (currentCard == null) {
            val emptyCardFace = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                background = makeStackedCardBackground()
                elevation = dp(6).toFloat()
                setPadding(dp(20), dp(20), dp(20), dp(28))
                minimumHeight = dp(136)
                cameraDistance = 8000f * resources.displayMetrics.density
            }
            quizCardFaceView = emptyCardFace

            val emptyPill = makeSidePill(
                label = "ALL CAUGHT UP",
                bgColor = Color.parseColor("#E6F9F2"),
                textColor = Color.parseColor("#047857"),
            )
            emptyCardFace.addView(emptyPill)

            val emptyTitle = TextView(this).apply {
                text = "Nice work! You finished your synced cards."
                setTextColor(Color.parseColor("#241152"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                setTypeface(null, Typeface.BOLD)
                setPadding(0, dp(10), 0, 0)
            }
            val emptyBody = TextView(this).apply {
                text = "Open Owli anytime to sync more due flashcards into your floating bubble."
                setTextColor(Color.parseColor("#4E3D75"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                setPadding(0, dp(6), 0, 0)
            }
            emptyCardFace.addView(emptyTitle)
            emptyCardFace.addView(emptyBody)

            root.addView(
                emptyCardFace,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { bottomMargin = dp(14) },
            )

            val emptyActionsRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
            }
            val openOwliBtn = makeGradientPillButton(
                label = "Open Owli",
                startColor = Color.parseColor("#8B3DFF"),
                endColor = Color.parseColor("#6D28D9"),
            ) {
                activeNudgeBanner = null
                removeQuizOverlay(clearPreviewIfIdle = true)
                val openIntent = Intent(this, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                }
                startActivity(openIntent)
            }
            val doneBtn = makePillButton(
                label = "Close",
                bgColor = Color.argb(46, 255, 255, 255),
                textColor = Color.WHITE,
                borderColor = Color.argb(115, 226, 212, 255),
            ) {
                activeNudgeBanner = null
                dismissQuizOverlayAnimated()
            }
            emptyActionsRow.addView(
                openOwliBtn,
                LinearLayout.LayoutParams(0, dp(46), 1.2f).apply { marginEnd = dp(10) },
            )
            emptyActionsRow.addView(
                doneBtn,
                LinearLayout.LayoutParams(0, dp(46), 0.9f),
            )
            root.addView(
                emptyActionsRow,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
            addQuizPomodoroFooter(root)
            return
        }

        val cardSurface = SwipeableCardLayout(this).apply {
            background = makeStackedCardBackground()
            elevation = dp(6).toFloat()
            setPadding(dp(20), dp(20), dp(20), dp(28))
            minimumHeight = dp(136)
            clipChildren = false
            clipToPadding = false
            cameraDistance = 8000f * resources.displayMetrics.density
            isBlocked = { isFlipping || isSwipingOut || isAnimatingOverlay }
        }
        quizCardFaceView = cardSurface

        val cardBody = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }

        val sidePill = if (isCardFlipped) {
            makeSidePill(
                label = "BACK · ANSWER",
                bgColor = Color.parseColor("#FEF3D6"),
                textColor = Color.parseColor("#B45309"),
            )
        } else {
            makeSidePill(
                label = "FRONT · QUESTION",
                bgColor = Color.parseColor("#F4EFFD"),
                textColor = Color.parseColor("#7C2AE8"),
            )
        }
        cardBody.addView(sidePill)

        val scrollContainer = MaxHeightScrollView(this, dp(220)).apply {
            isFillViewport = false
            isVerticalScrollBarEnabled = true
        }
        val cardText = TextView(this).apply {
            text = if (isCardFlipped) currentCard.back else currentCard.front
            setTextColor(Color.parseColor("#241152"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, if (isCardFlipped) 15.5f else 16.5f)
            setTypeface(null, if (isCardFlipped) Typeface.NORMAL else Typeface.BOLD)
            setLineSpacing(0f, 1.25f)
            setPadding(0, dp(12), 0, dp(4))
        }
        scrollContainer.addView(cardText)
        cardBody.addView(
            scrollContainer,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        cardSurface.addView(
            cardBody,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        // Live Tinder-style swipe stamp overlays inside the top corners of the card face
        val gotItStamp = makeSwipeStampPill(
            label = "GOT IT ✓",
            bgColor = Color.parseColor("#10B981"),
            rotationDeg = -4f,
        )
        cardSurface.addView(
            gotItStamp,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or Gravity.START,
            ),
        )

        val stillLearningStamp = makeSwipeStampPill(
            label = "STILL LEARNING ↺",
            bgColor = Color.parseColor("#F59E0B"),
            rotationDeg = 4f,
        )
        cardSurface.addView(
            stillLearningStamp,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or Gravity.END,
            ),
        )

        attachSwipeAndTapGestures(
            cardSurface = cardSurface,
            gotItStamp = gotItStamp,
            stillLearningStamp = stillLearningStamp,
            currentCard = currentCard,
        )

        root.addView(
            cardSurface,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = dp(14) },
        )

        if (!isCardFlipped) {
            val flipBtn = makeGradientPillButton(
                label = "Flip Card",
                startColor = Color.parseColor("#8B3DFF"),
                endColor = Color.parseColor("#6D28D9"),
            ) {
                animateFlipCard()
            }
            root.addView(
                flipBtn,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    dp(46),
                ),
            )
        } else {
            val actionsRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
            }
            val stillLearningBtn = makePillButton(
                label = "Still Learning",
                bgColor = Color.parseColor("#FEF3D6"),
                textColor = Color.parseColor("#6E4508"),
                borderColor = Color.argb(145, 245, 176, 65),
            ) {
                if (isFlipping || isSwipingOut || isAnimatingOverlay) return@makePillButton
                recordCardRating(currentCard, "stillLearning")
            }
            val gotItBtn = makePillButton(
                label = "Got It",
                bgColor = Color.parseColor("#10B981"),
                textColor = Color.WHITE,
                borderColor = null,
            ) {
                if (isFlipping || isSwipingOut || isAnimatingOverlay) return@makePillButton
                recordCardRating(currentCard, "gotIt")
            }

            actionsRow.addView(
                stillLearningBtn,
                LinearLayout.LayoutParams(0, dp(46), 1f).apply { marginEnd = dp(10) },
            )
            actionsRow.addView(
                gotItBtn,
                LinearLayout.LayoutParams(0, dp(46), 1f),
            )
            root.addView(
                actionsRow,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
        }

        addQuizPomodoroFooter(root)
    }

    private fun addQuizPomodoroFooter(root: LinearLayout) {
        val footerBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(Color.argb(232, 38, 16, 88))
                setStroke(dp(1), Color.argb(150, 159, 95, 243))
            }
            setPadding(dp(12), dp(7), dp(8), dp(7))
        }

        val statusDot = View(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#F5B041"))
            }
            visibility = View.GONE
        }
        footerBar.addView(
            statusDot,
            LinearLayout.LayoutParams(dp(8), dp(8)).apply {
                marginEnd = dp(7)
            },
        )

        val statusText = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            setTypeface(null, Typeface.BOLD)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            fontFeatureSettings = "tnum"
        }
        footerBar.addView(
            statusText,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(8)
            },
        )

        val primaryBtn = TextView(this).apply {
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            setTypeface(null, Typeface.BOLD)
            setPadding(dp(11), dp(5), dp(11), dp(5))
            setOnClickListener {
                handleNativePomodoroPrimaryAction()
            }
        }
        footerBar.addView(
            primaryBtn,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        val resetBtn = TextView(this).apply {
            text = "↺"
            gravity = Gravity.CENTER
            setTextColor(Color.parseColor("#E6DCFF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(null, Typeface.BOLD)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.argb(56, 255, 255, 255))
                setStroke(dp(1), Color.argb(72, 159, 95, 243))
            }
            visibility = View.GONE
            setOnClickListener {
                handleNativePomodoroResetAction()
            }
        }
        footerBar.addView(
            resetBtn,
            LinearLayout.LayoutParams(dp(28), dp(28)).apply {
                marginStart = dp(6)
            },
        )

        quizPomodoroFooterView = footerBar
        quizPomodoroDotView = statusDot
        quizPomodoroStatusTextView = statusText
        quizPomodoroPrimaryBtnView = primaryBtn
        quizPomodoroResetBtnView = resetBtn

        updateQuizPomodoroFooterVisuals()

        root.addView(
            footerBar,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(12) },
        )
    }

    private fun attachSwipeAndTapGestures(
        cardSurface: SwipeableCardLayout,
        gotItStamp: TextView,
        stillLearningStamp: TextView,
        currentCard: CachedFlashcard,
    ) {
        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop
        val flingVelocityThreshold = 450f * resources.displayMetrics.density

        fun updateCardDrag(dx: Float) {
            val cardWidth = cardSurface.width.coerceAtLeast(1).toFloat()
            val swipeThreshold = cardWidth * 0.30f
            cardSurface.translationX = dx
            cardSurface.rotation = (dx / cardWidth) * 10f
            val progress = (abs(dx) / swipeThreshold).coerceIn(0f, 1f)
            if (dx > 0f) {
                gotItStamp.alpha = progress
                stillLearningStamp.alpha = 0f
            } else {
                stillLearningStamp.alpha = progress
                gotItStamp.alpha = 0f
            }
        }

        fun springCardBack() {
            cardSurface.animate()
                .translationX(0f)
                .rotation(0f)
                .setDuration(180L)
                .setInterpolator(OvershootInterpolator(1.1f))
                .start()
            gotItStamp.animate()
                .alpha(0f)
                .setDuration(140L)
                .start()
            stillLearningStamp.animate()
                .alpha(0f)
                .setDuration(140L)
                .start()
        }

        cardSurface.onDragStart = { dx ->
            cardSurface.animate().cancel()
            gotItStamp.animate().cancel()
            stillLearningStamp.animate().cancel()
            updateCardDrag(dx)
        }
        cardSurface.onTapWithoutDrag = {
            animateFlipCard()
        }

        cardSurface.setOnTouchListener { _, event ->
            if (cardSurface.isBlocked()) return@setOnTouchListener true
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    cardSurface.downX = event.rawX
                    cardSurface.downY = event.rawY
                    cardSurface.isHorizontalSwipe = false
                    cardSurface.isVerticalScroll = false
                    cardSurface.hasMovedBeyondSlop = false
                    cardSurface.resetVelocityTracker(event)
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    cardSurface.addRawMovement(event)
                    val dx = event.rawX - cardSurface.downX
                    val dy = event.rawY - cardSurface.downY
                    if (!cardSurface.isHorizontalSwipe && !cardSurface.isVerticalScroll) {
                        if (abs(dx) > touchSlop && abs(dx) > abs(dy)) {
                            cardSurface.isHorizontalSwipe = true
                            cardSurface.hasMovedBeyondSlop = true
                            cardSurface.parent?.requestDisallowInterceptTouchEvent(true)
                            cardSurface.animate().cancel()
                            gotItStamp.animate().cancel()
                            stillLearningStamp.animate().cancel()
                        } else if (abs(dy) > touchSlop) {
                            cardSurface.isVerticalScroll = true
                            cardSurface.hasMovedBeyondSlop = true
                        }
                    }
                    if (cardSurface.isHorizontalSwipe) {
                        updateCardDrag(dx)
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    cardSurface.addRawMovement(event)
                    val vx = cardSurface.computeXVelocityAndRecycle()
                    val dx = event.rawX - cardSurface.downX
                    val wasHorizontalSwipe = cardSurface.isHorizontalSwipe
                    val wasTap = !wasHorizontalSwipe &&
                        !cardSurface.isVerticalScroll &&
                        !cardSurface.hasMovedBeyondSlop

                    cardSurface.resetGestureFlags()

                    if (wasHorizontalSwipe) {
                        val cardWidth = cardSurface.width.coerceAtLeast(1).toFloat()
                        val swipeThreshold = cardWidth * 0.30f
                        val isStrongFling = abs(vx) >= flingVelocityThreshold &&
                            (vx * dx > 0f) &&
                            abs(dx) > touchSlop
                        if (abs(dx) >= swipeThreshold || isStrongFling) {
                            val swipedRight = dx > 0f
                            isSwipingOut = true
                            if (swipedRight) {
                                gotItStamp.alpha = 1f
                                stillLearningStamp.alpha = 0f
                            } else {
                                stillLearningStamp.alpha = 1f
                                gotItStamp.alpha = 0f
                            }
                            val targetX = if (swipedRight) cardWidth * 1.25f else -cardWidth * 1.25f
                            val targetRotation = if (swipedRight) 14f else -14f
                            cardSurface.animate()
                                .translationX(targetX)
                                .rotation(targetRotation)
                                .alpha(0f)
                                .setDuration(180L)
                                .setInterpolator(AccelerateInterpolator())
                                .withEndAction {
                                    isSwipingOut = false
                                    if (quizOverlayView != null) {
                                        recordCardRating(
                                            card = currentCard,
                                            result = if (swipedRight) "gotIt" else "stillLearning",
                                        )
                                    }
                                }
                                .start()
                        } else {
                            springCardBack()
                        }
                    } else if (wasTap) {
                        animateFlipCard()
                    }
                    true
                }
                MotionEvent.ACTION_CANCEL -> {
                    val wasHorizontalSwipe = cardSurface.isHorizontalSwipe
                    cardSurface.recycleVelocityTracker()
                    cardSurface.resetGestureFlags()
                    if (wasHorizontalSwipe) {
                        springCardBack()
                    }
                    true
                }
                else -> false
            }
        }
    }

    private fun makeSwipeStampPill(
        label: String,
        bgColor: Int,
        rotationDeg: Float,
    ): TextView {
        return TextView(this).apply {
            text = label
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            setTypeface(null, Typeface.BOLD)
            letterSpacing = 0.06f
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(bgColor)
                setStroke(dpf(1.5f), Color.argb(210, 255, 255, 255))
            }
            elevation = dp(4).toFloat()
            setPadding(dp(11), dp(5), dp(11), dp(5))
            rotation = rotationDeg
            alpha = 0f
        }
    }

    private fun animateFlipCard() {
        if (isFlipping || isSwipingOut || isAnimatingOverlay) return
        OwliSoundManager.play(this, OwliSoundManager.SOUND_FLIP)
        val face = quizCardFaceView
        if (face == null) {
            isCardFlipped = !isCardFlipped
            renderQuizOverlay()
            return
        }

        val targetFlipped = !isCardFlipped
        val firstHalfAngle = if (targetFlipped) 82f else -82f
        val secondHalfStartAngle = if (targetFlipped) -82f else 82f

        isFlipping = true
        face.animate().cancel()
        face.animate()
            .scaleX(0.06f)
            .scaleY(0.96f)
            .rotationY(firstHalfAngle)
            .setDuration(90L)
            .setInterpolator(AccelerateInterpolator())
            .withEndAction {
                isCardFlipped = targetFlipped
                renderQuizOverlay()
                val newFace = quizCardFaceView
                if (newFace != null) {
                    newFace.scaleX = 0.06f
                    newFace.scaleY = 0.96f
                    newFace.rotationY = secondHalfStartAngle
                    newFace.animate()
                        .scaleX(1f)
                        .scaleY(1f)
                        .rotationY(0f)
                        .setDuration(90L)
                        .setInterpolator(DecelerateInterpolator())
                        .withEndAction { isFlipping = false }
                        .start()
                } else {
                    isFlipping = false
                }
            }
            .start()
    }

    private fun makeStackedCardBackground(): LayerDrawable {
        val backPlate = GradientDrawable().apply {
            cornerRadius = dp(20).toFloat()
            setColor(Color.parseColor("#C8B2FA"))
        }
        val frontFace = GradientDrawable().apply {
            cornerRadius = dp(20).toFloat()
            setColor(Color.WHITE)
        }
        val inset = dp(8)
        return LayerDrawable(arrayOf(backPlate, frontFace)).apply {
            // Layer 0 (lavender back-plate): 8dp left/right/top, 0dp bottom
            setLayerInset(0, inset, inset, inset, 0)
            // Layer 1 (white card face): 0dp left/right/top, 8dp bottom
            setLayerInset(1, 0, 0, 0, inset)
        }
    }

    private fun makeSidePill(label: String, bgColor: Int, textColor: Int): TextView {
        return TextView(this).apply {
            text = label
            setTextColor(textColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setTypeface(null, Typeface.BOLD)
            letterSpacing = 0.06f
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(bgColor)
            }
            setPadding(dp(10), dp(4), dp(10), dp(4))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
        }
    }

    private fun makeGradientPillButton(
        label: String,
        startColor: Int,
        endColor: Int,
        onClick: () -> Unit,
    ): TextView {
        return TextView(this).apply {
            text = label
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f)
            setTypeface(null, Typeface.BOLD)
            background = GradientDrawable(
                GradientDrawable.Orientation.LEFT_RIGHT,
                intArrayOf(startColor, endColor),
            ).apply {
                cornerRadius = dp(999).toFloat()
            }
            elevation = dp(4).toFloat()
            setOnClickListener { onClick() }
        }
    }

    private fun makePillButton(
        label: String,
        bgColor: Int,
        textColor: Int,
        borderColor: Int?,
        onClick: () -> Unit,
    ): TextView {
        return TextView(this).apply {
            text = label
            gravity = Gravity.CENTER
            setTextColor(textColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setTypeface(null, Typeface.BOLD)
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(bgColor)
                if (borderColor != null) {
                    setStroke(dpf(1.5f), borderColor)
                }
            }
            elevation = dp(3).toFloat()
            setOnClickListener { onClick() }
        }
    }

    private fun recordCardRating(
        card: CachedFlashcard,
        result: String,
    ) {
        if (result == "gotIt") {
            OwliSoundManager.play(this, OwliSoundManager.SOUND_GOT_IT)
        }
        appendPendingRating(this, card.deckId, card.cardId, result)
        ratingListener?.invoke(card.deckId, card.cardId, result)

        if (currentCardIndex < dueCards.size) {
            dueCards.removeAt(currentCardIndex)
            if (currentCardIndex >= dueCards.size) {
                currentCardIndex = 0
            }
        }
        persistCurrentCards()
        updateDueCountBadge()
        isCardFlipped = false
        isFlipping = false
        isSwipingOut = false
        renderQuizOverlay()

        val nextFace = quizCardFaceView
        if (nextFace != null) {
            nextFace.scaleX = 0.94f
            nextFace.scaleY = 0.94f
            nextFace.alpha = 0f
            nextFace.animate()
                .scaleX(1f)
                .scaleY(1f)
                .alpha(1f)
                .setDuration(160L)
                .setInterpolator(DecelerateInterpolator())
                .start()
        }
    }

    private fun persistCurrentCards() {
        val array = JSONArray()
        for (card in dueCards) {
            val obj = JSONObject()
                .put("deckId", card.deckId)
                .put("deckTitle", card.deckTitle)
                .put("cardId", card.cardId)
                .put("front", card.front)
                .put("back", card.back)
            array.put(obj)
        }
        saveDueCardsJson(this, array.toString())
        OwliFlashcardWidgetProvider.refreshAllWidgets(this)
    }

    private fun checkDoomscrollShield() {
        if (isAppInForeground) {
            resetFocusGraceTracking()
            resetWatchedSessionTracking()
            return
        }
        if (!shieldEnabled || effectiveWatchedPackages.isEmpty()) {
            resetFocusGraceTracking()
            resetWatchedSessionTracking()
            return
        }
        if (quizOverlayView != null || speechBubbleView != null || isAnimatingOverlay) return

        val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        val isScreenInteractive = powerManager?.isInteractive ?: true
        val isDeviceLocked = keyguardManager?.isKeyguardLocked ?: false
        if (!isScreenInteractive || isDeviceLocked) {
            lastDetectedForegroundPackage = null
            resetFocusGraceTracking()
            resetWatchedSessionTracking()
            return
        }

        if (!hasUsageAccessPermission(this)) {
            if (!loggedMissingUsageAccess) {
                loggedMissingUsageAccess = true
                Log.w(
                    TAG,
                    "Doomscroll Shield poll skipped: Usage Access permission (PACKAGE_USAGE_STATS) is not granted.",
                )
            }
            return
        }
        loggedMissingUsageAccess = false

        val now = System.currentTimeMillis()

        // State 1 — Break Active: pause Doomscroll Shield nudges for guilt-free break scrolling.
        // Break completion is handled immediately by pomodoroTickRunnable -> handleBreakFinished().
        if (isBreakActiveNow(now)) {
            resetFocusGraceTracking()
            resetWatchedSessionTracking()
            return
        }

        val usageStatsManager =
            getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager ?: return
        val foregroundPackage = detectCurrentForegroundPackage(usageStatsManager, now)
        val matchedCanonical = foregroundPackage?.let { canonicalWatchedPackage(it) }
        val inWatchedApp = matchedCanonical != null

        if (foregroundPackage != lastLoggedForegroundPackage) {
            lastLoggedForegroundPackage = foregroundPackage
            Log.d(
                TAG,
                "Foreground app detected: pkg=${foregroundPackage ?: "none"}, " +
                    "watched=$inWatchedApp (canonical=${matchedCanonical ?: "none"}), " +
                    "mode=${if (isFocusActiveNow(now)) "FOCUS" else "IDLE"}",
            )
        }

        // State 2 — Focus Active: poll every 5s, allow a 30s grace period for quick replies,
        // then nudge with a 2-minute cooldown.
        if (isFocusActiveNow(now)) {
            resetWatchedSessionTracking()
            if (!inWatchedApp) {
                resetFocusGraceTracking()
                return
            }
            if (focusGraceStartMs == 0L) {
                focusGraceStartMs = now
                Log.d(
                    TAG,
                    "Focus mode watched app entered: pkg=$foregroundPackage (grace=${FOCUS_GRACE_PERIOD_MS / 1000}s).",
                )
                return
            }
            val graceElapsedMs = now - focusGraceStartMs
            if (graceElapsedMs < FOCUS_GRACE_PERIOD_MS) {
                return
            }

            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val lastFocusNudgeMs = prefs.getLong(KEY_FOCUS_LAST_NUDGE_MS, 0L)
            if (now - lastFocusNudgeMs < FOCUS_SHIELD_COOLDOWN_MS) return

            val remainingSec = computeEffectiveRemainingSeconds(now)
            val minsLeft = ((remainingSec + 59) / 60).coerceAtLeast(1)
            Log.d(
                TAG,
                "Threshold reached in FOCUS mode! pkg=$foregroundPackage, " +
                    "dwell=${graceElapsedMs / 1000}s >= grace=${FOCUS_GRACE_PERIOD_MS / 1000}s. Triggering shield overlay.",
            )
            prefs.edit().putLong(KEY_FOCUS_LAST_NUDGE_MS, now).apply()
            focusGraceStartMs = 0L
            triggerShieldNudgeOnMainThread(
                "Focus active (${minsLeft}m left) — knock out 2 quick cards instead?",
            )
            return
        }

        // State 3 — Pomodoro Idle (or Paused): live continuous dwell-time tracking
        // against thresholdMinutes so scrolling inside single-Activity apps (Reels,
        // Shorts, TikTok) always triggers reliably, even with 0 synced cards.
        resetFocusGraceTracking()
        if (matchedCanonical == null) {
            watchedSessionCanonicalPackage = null
            watchedSessionStartMs = 0L
            return
        }

        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val lastNudgeMs = prefs.getLong(KEY_LAST_NUDGE_MS, 0L)
        val thresholdMs = thresholdMinutes * 60_000L
        val idleCooldownMs = minOf(SHIELD_COOLDOWN_MS, thresholdMs).coerceAtLeast(60_000L)

        if (watchedSessionCanonicalPackage != matchedCanonical || watchedSessionStartMs <= 0L) {
            watchedSessionCanonicalPackage = matchedCanonical
            val anchorFloor = maxOf(shieldArmedAtMs, lastNudgeMs)
            val eventAnchor = if (
                lastDetectedForegroundEventMs > anchorFloor &&
                lastDetectedForegroundEventMs <= now
            ) {
                lastDetectedForegroundEventMs
            } else {
                now
            }
            watchedSessionStartMs = eventAnchor
            Log.d(
                TAG,
                "Started watched session: pkg=$foregroundPackage (canonical=$matchedCanonical), " +
                    "threshold=${thresholdMinutes}m, dueCards=${dueCards.size}.",
            )
        }

        val dwellMs = (now - watchedSessionStartMs).coerceAtLeast(0L)
        if (now - lastNudgeMs < idleCooldownMs) {
            return
        }

        if (dwellMs >= thresholdMs) {
            Log.d(
                TAG,
                "Threshold reached in IDLE mode! pkg=$foregroundPackage, " +
                    "dwell=${dwellMs / 1000}s >= threshold=${thresholdMs / 1000}s. Triggering shield overlay.",
            )
            prefs.edit().putLong(KEY_LAST_NUDGE_MS, now).apply()
            // Reset session start so dismissing and continuing to scroll another full
            // threshold interval cleanly re-triggers the nudge.
            watchedSessionStartMs = now
            triggerShieldNudgeOnMainThread(DEFAULT_SPEECH_NUDGE_MESSAGE)
        }
    }

    private fun detectCurrentForegroundPackage(
        usageStatsManager: UsageStatsManager,
        nowMs: Long,
    ): String? {
        val queryStart = if (lastForegroundQueryEndMs > 0L && lastDetectedForegroundPackage != null) {
            maxOf(lastForegroundQueryEndMs - 5_000L, nowMs - FOREGROUND_EVENT_LOOKBACK_MS)
        } else {
            nowMs - FOREGROUND_EVENT_LOOKBACK_MS
        }
        lastForegroundQueryEndMs = nowMs

        val events = try {
            usageStatsManager.queryEvents(queryStart, nowMs)
        } catch (error: Exception) {
            Log.e(TAG, "UsageStatsManager.queryEvents failed", error)
            return lastDetectedForegroundPackage
        }

        val event = UsageEvents.Event()
        var latestPackage = lastDetectedForegroundPackage
        var latestEventTimeMs = lastDetectedForegroundEventMs
        var sawInteractiveEvent = false

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val pkg = event.packageName
            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> {
                    if (!pkg.isNullOrBlank() && pkg !in IGNORED_SYSTEM_PACKAGES) {
                        if (pkg != latestPackage) {
                            latestEventTimeMs = event.timeStamp
                        }
                        latestPackage = pkg
                        sawInteractiveEvent = true
                    }
                }
                UsageEvents.Event.USER_INTERACTION -> {
                    if (!pkg.isNullOrBlank() && pkg !in IGNORED_SYSTEM_PACKAGES) {
                        if (latestPackage == null) {
                            latestPackage = pkg
                            latestEventTimeMs = event.timeStamp
                        } else if (pkg == latestPackage) {
                            sawInteractiveEvent = true
                        }
                    }
                }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE,
                UsageEvents.Event.KEYGUARD_SHOWN,
                -> {
                    latestPackage = null
                    latestEventTimeMs = 0L
                }
            }
        }

        if (latestPackage == null) {
            // Fallback for OEMs that prune older UsageEvents aggressively while an app stays open.
            val recentStats = try {
                usageStatsManager.queryUsageStats(
                    UsageStatsManager.INTERVAL_BEST,
                    nowMs - 10L * 60_000L,
                    nowMs,
                )
            } catch (_: Exception) {
                null
            }
            val recentTop = recentStats
                ?.filter { !it.packageName.isNullOrBlank() && it.packageName !in IGNORED_SYSTEM_PACKAGES }
                ?.maxByOrNull { it.lastTimeUsed }
            if (recentTop != null && nowMs - recentTop.lastTimeUsed <= 2L * 60_000L) {
                latestPackage = recentTop.packageName
                latestEventTimeMs = recentTop.lastTimeUsed
            }
        } else if (sawInteractiveEvent && latestEventTimeMs == 0L) {
            latestEventTimeMs = nowMs
        }

        lastDetectedForegroundPackage = latestPackage
        lastDetectedForegroundEventMs = latestEventTimeMs
        return latestPackage
    }

    private fun canonicalWatchedPackage(packageName: String): String? {
        if (packageName !in effectiveWatchedPackages) return null
        if (packageName in watchedPackages) return packageName
        return PACKAGE_ALIAS_TO_CANONICAL[packageName]?.takeIf { it in watchedPackages }
            ?: packageName
    }

    private fun expandWatchedPackageAliases(packages: Set<String>): Set<String> {
        if (packages.isEmpty()) return emptySet()
        val expanded = LinkedHashSet<String>(packages.size * 2)
        for (pkg in packages) {
            expanded.add(pkg)
            CANONICAL_TO_PACKAGE_ALIASES[pkg]?.let { expanded.addAll(it) }
        }
        return expanded
    }

    private fun removeBubbleView() {
        runOnMainThread {
            val view = bubbleView ?: return@runOnMainThread
            bubbleView = null
            orbContainerView = null
            pomodoroRingView = null
            pomodoroPillView = null
            bubbleParams = null
            dueBadgeView = null
            view.animate().cancel()
            try {
                windowManager.removeView(view)
            } catch (error: Exception) {
                Log.w(TAG, "windowManager.removeView failed for bubbleView: ${error.message}")
            }
        }
    }

    private fun removeQuizOverlay(clearPreviewIfIdle: Boolean) {
        runOnMainThread {
            cancelPendingBubbleReturn()
            val overlayRoot = quizOverlayView
            val scrimView = quizScrimView
            val shell = quizCardShellView
            val contentColumn = quizContentView
            val cardFace = quizCardFaceView

            quizOverlayView = null
            quizScrimView = null
            quizCardShellView = null
            quizContentView = null
            quizCardFaceView = null
            clearQuizPomodoroFooterRefs()
            isFlipping = false
            isSwipingOut = false
            isAnimatingOverlay = false

            cardFace?.animate()?.cancel()
            contentColumn?.animate()?.cancel()
            shell?.animate()?.cancel()
            scrimView?.animate()?.cancel()
            overlayRoot?.animate()?.cancel()

            if (overlayRoot != null) {
                try {
                    windowManager.removeView(overlayRoot)
                } catch (error: Exception) {
                    Log.w(TAG, "windowManager.removeView failed for quizOverlayView: ${error.message}")
                }
            }
            val bubble = bubbleView
            if (bubbleEnabled && !isAppInForeground && bubble != null && bubble.visibility == View.INVISIBLE) {
                bubble.animate().cancel()
                bubble.visibility = View.VISIBLE
                bubble.alpha = 1f
                bubble.scaleX = 1f
                bubble.scaleY = 1f
            }
            if (clearPreviewIfIdle && speechBubbleView == null &&
                (!bubbleEnabled || (previewOverride && isAppInForeground))
            ) {
                previewOverride = false
                hideBubbleImmediately()
            }
        }
    }

    private fun overlayWindowType(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
    }

    private fun dp(value: Int): Int {
        return (value * resources.displayMetrics.density).toInt()
    }

    private fun dpf(value: Float): Int {
        return (value * resources.displayMetrics.density).toInt().coerceAtLeast(1)
    }

    /**
     * Flashcard surface container that intercepts horizontal drags over a nested [ScrollView]
     * for Tinder-style swipe-to-rate while preserving vertical text scrolling and tap-to-flip.
     */
    private class SwipeableCardLayout(context: Context) : FrameLayout(context) {
        private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
        private var velocityTracker: VelocityTracker? = null

        var downX: Float = 0f
        var downY: Float = 0f
        var isHorizontalSwipe: Boolean = false
        var isVerticalScroll: Boolean = false
        var hasMovedBeyondSlop: Boolean = false

        var isBlocked: () -> Boolean = { false }
        var onDragStart: ((Float) -> Unit)? = null
        var onTapWithoutDrag: (() -> Unit)? = null

        fun resetGestureFlags() {
            isHorizontalSwipe = false
            isVerticalScroll = false
            hasMovedBeyondSlop = false
        }

        fun resetVelocityTracker(event: MotionEvent) {
            recycleVelocityTracker()
            velocityTracker = VelocityTracker.obtain()
            addRawMovement(event)
        }

        fun addRawMovement(event: MotionEvent) {
            val tracker = velocityTracker ?: return
            val rawEvent = MotionEvent.obtain(event)
            rawEvent.setLocation(event.rawX, event.rawY)
            tracker.addMovement(rawEvent)
            rawEvent.recycle()
        }

        fun computeXVelocityAndRecycle(): Float {
            val tracker = velocityTracker ?: return 0f
            tracker.computeCurrentVelocity(1000)
            val vx = tracker.xVelocity
            recycleVelocityTracker()
            return vx
        }

        fun recycleVelocityTracker() {
            velocityTracker?.recycle()
            velocityTracker = null
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            if (isBlocked()) return true
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.rawX
                    downY = ev.rawY
                    resetGestureFlags()
                    resetVelocityTracker(ev)
                    return false
                }
                MotionEvent.ACTION_MOVE -> {
                    addRawMovement(ev)
                    val dx = ev.rawX - downX
                    val dy = ev.rawY - downY
                    if (!isHorizontalSwipe && !isVerticalScroll) {
                        if (abs(dx) > touchSlop && abs(dx) > abs(dy)) {
                            isHorizontalSwipe = true
                            hasMovedBeyondSlop = true
                            parent?.requestDisallowInterceptTouchEvent(true)
                            onDragStart?.invoke(dx)
                            return true
                        } else if (abs(dy) > touchSlop && abs(dy) >= abs(dx)) {
                            isVerticalScroll = true
                            hasMovedBeyondSlop = true
                            return false
                        }
                    }
                    return isHorizontalSwipe
                }
                MotionEvent.ACTION_UP -> {
                    val wasTap = !isHorizontalSwipe && !isVerticalScroll && !hasMovedBeyondSlop
                    recycleVelocityTracker()
                    resetGestureFlags()
                    if (wasTap) {
                        onTapWithoutDrag?.invoke()
                        return true
                    }
                    return false
                }
                MotionEvent.ACTION_CANCEL -> {
                    recycleVelocityTracker()
                    resetGestureFlags()
                    return false
                }
            }
            return false
        }

        override fun onDetachedFromWindow() {
            recycleVelocityTracker()
            super.onDetachedFromWindow()
        }
    }

    /** ScrollView capped at [maxHeightPx] so long flashcards scroll without overflowing. */
    private class MaxHeightScrollView(
        context: Context,
        private val maxHeightPx: Int,
    ) : ScrollView(context) {
        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val mode = MeasureSpec.getMode(heightMeasureSpec)
            val size = MeasureSpec.getSize(heightMeasureSpec)
            val maxAllowed = if (mode == MeasureSpec.UNSPECIFIED) {
                maxHeightPx
            } else {
                min(size, maxHeightPx)
            }
            super.onMeasure(
                widthMeasureSpec,
                MeasureSpec.makeMeasureSpec(maxAllowed, MeasureSpec.AT_MOST),
            )
        }
    }

    /** Small speech-bubble pointer triangle aimed at the floating Owli orb. */
    private class TrianglePointerView(
        context: Context,
        private val pointsRight: Boolean,
    ) : View(context) {
        private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#FFF8E8")
            style = Paint.Style.FILL
        }
        private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#F5B041")
            style = Paint.Style.STROKE
            strokeWidth = 1.5f * context.resources.displayMetrics.density
            strokeJoin = Paint.Join.ROUND
        }

        override fun onDraw(canvas: Canvas) {
            val w = width.toFloat()
            val h = height.toFloat()
            val fillPath = Path()
            val strokePath = Path()

            if (pointsRight) {
                fillPath.moveTo(0f, 0f)
                fillPath.lineTo(w, h * 0.5f)
                fillPath.lineTo(0f, h)
                fillPath.close()

                strokePath.moveTo(0f, 0f)
                strokePath.lineTo(w, h * 0.5f)
                strokePath.lineTo(0f, h)
            } else {
                fillPath.moveTo(w, 0f)
                fillPath.lineTo(0f, h * 0.5f)
                fillPath.lineTo(w, h)
                fillPath.close()

                strokePath.moveTo(w, 0f)
                strokePath.lineTo(0f, h * 0.5f)
                strokePath.lineTo(w, h)
            }

            canvas.drawPath(fillPath, fillPaint)
            canvas.drawPath(strokePath, strokePaint)
        }
    }

    /** Circular progress ring overlaid on the 64dp floating Owli orb during Pomodoro sessions. */
    private class PomodoroRingView(context: Context) : View(context) {
        private val density = context.resources.displayMetrics.density
        private val arcBounds = RectF()
        private var progress: Float = 1f

        private val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 3.0f * density
            color = Color.argb(68, 255, 255, 255)
        }

        private val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 3.5f * density
            strokeCap = Paint.Cap.ROUND
            color = Color.parseColor("#F5B041")
        }

        fun updateProgress(progress: Float, color: Int) {
            this.progress = progress.coerceIn(0f, 1f)
            arcPaint.color = color
            invalidate()
        }

        override fun onDraw(canvas: Canvas) {
            val inset = arcPaint.strokeWidth / 2f
            arcBounds.set(
                inset,
                inset,
                width.toFloat() - inset,
                height.toFloat() - inset,
            )
            canvas.drawArc(arcBounds, 0f, 360f, false, trackPaint)
            if (progress > 0f) {
                canvas.drawArc(arcBounds, -90f, 360f * progress, false, arcPaint)
            }
        }
    }

    /** Subtle top-right 4-point star sparkles decorating the Cosmic quiz shell. */
    private class CosmicSparkleAccentView(context: Context) : View(context) {
        private val goldPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(150, 245, 176, 65)
            style = Paint.Style.FILL
        }
        private val whitePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(110, 255, 255, 255)
            style = Paint.Style.FILL
        }

        override fun onDraw(canvas: Canvas) {
            val density = resources.displayMetrics.density
            drawFourPointStar(canvas, width * 0.72f, height * 0.34f, 6.5f * density, goldPaint)
            drawFourPointStar(canvas, width * 0.44f, height * 0.24f, 3.8f * density, whitePaint)
        }

        private fun drawFourPointStar(
            canvas: Canvas,
            cx: Float,
            cy: Float,
            arm: Float,
            paint: Paint,
        ) {
            val path = Path().apply {
                moveTo(cx, cy - arm)
                quadTo(cx, cy, cx + arm, cy)
                quadTo(cx, cy, cx, cy + arm)
                quadTo(cx, cy, cx - arm, cy)
                quadTo(cx, cy, cx, cy - arm)
                close()
            }
            canvas.drawPath(path, paint)
        }
    }

    private fun blendColors(fromColor: Int, toColor: Int, ratio: Float): Int {
        val t = ratio.coerceIn(0f, 1f)
        val inv = 1f - t
        val a = (Color.alpha(fromColor) * inv + Color.alpha(toColor) * t).toInt()
        val r = (Color.red(fromColor) * inv + Color.red(toColor) * t).toInt()
        val g = (Color.green(fromColor) * inv + Color.green(toColor) * t).toInt()
        val b = (Color.blue(fromColor) * inv + Color.blue(toColor) * t).toInt()
        return Color.argb(a, r, g, b)
    }

    companion object {
        private const val TAG = "OwliShield"

        const val ACTION_START = "com.example.owli.action.START_STUDY_BUBBLE"
        const val ACTION_START_SHIELD = "com.example.owli.action.START_DOOMSCROLL_SHIELD"
        const val ACTION_STOP = "com.example.owli.action.STOP_STUDY_BUBBLE"
        const val ACTION_REFRESH_DATA = "com.example.owli.action.REFRESH_STUDY_BUBBLE"
        const val ACTION_TRIGGER_TEST_NUDGE = "com.example.owli.action.TRIGGER_TEST_NUDGE"

        private const val OWLI_ASSET_PATH = "flutter_assets/assets/images/owli_logo.png"
        private const val QUIZ_CONTENT_VIEW_ID = 0x504F574C

        private const val NOTIFICATION_CHANNEL_ID = "owli_study_bubble_channel"
        private const val NOTIFICATION_ID = 4208
        private const val SHIELD_POLL_INTERVAL_MS = 5_000L
        private const val FOCUS_SHIELD_POLL_INTERVAL_MS = 5_000L
        private const val FOREGROUND_EVENT_LOOKBACK_MS = 60L * 60_000L
        private const val SHIELD_COOLDOWN_MS = 15L * 60_000L
        private const val FOCUS_SHIELD_COOLDOWN_MS = 2L * 60_000L
        private const val FOCUS_GRACE_PERIOD_MS = 30_000L
        private const val POMODORO_TICK_INTERVAL_MS = 1_000L
        private const val DEFAULT_FOCUS_MINUTES = 25
        private const val BREAK_FINAL_WARNING_SEC = 60
        private const val SPEECH_AUTO_DISMISS_MS = 15_000L

        private val IGNORED_SYSTEM_PACKAGES = setOf(
            "com.android.systemui",
            "android",
        )

        // Regional & Lite package aliases so selecting TikTok/Instagram/Facebook/X/YouTube
        // works across Global and Southeast Asia Play Store variants.
        private val CANONICAL_TO_PACKAGE_ALIASES: Map<String, List<String>> = mapOf(
            "com.zhiliaoapp.musically" to listOf(
                "com.ss.android.ugc.trill",
                "com.zhiliaoapp.musically.go",
                "com.ss.android.ugc.trill.go",
                "com.ss.android.ugc.aweme",
            ),
            "com.instagram.android" to listOf(
                "com.instagram.lite",
            ),
            "com.google.android.youtube" to listOf(
                "com.google.android.apps.youtube.kids",
            ),
            "com.facebook.katana" to listOf(
                "com.facebook.lite",
                "com.facebook.wakizashi",
            ),
            "com.twitter.android" to listOf(
                "com.twitter.android.lite",
            ),
        )

        private val PACKAGE_ALIAS_TO_CANONICAL: Map<String, String> =
            CANONICAL_TO_PACKAGE_ALIASES.entries
                .flatMap { (canonical, aliases) -> aliases.map { alias -> alias to canonical } }
                .toMap()

        private const val DEFAULT_SPEECH_NUDGE_MESSAGE =
            "Scrolling for a bit? Tap for 3 quick cards ✨"
        private const val BREAK_OVER_SPEECH_NUDGE_MESSAGE =
            "Break's over! Jump back in or knock out 3 quick cards ✨"
        private const val DEFAULT_QUIZ_NUDGE_MESSAGE =
            "You've been scrolling — knock out 3 quick cards?"

        const val PREFS_NAME = "owli_study_bubble_prefs"
        const val KEY_DUE_CARDS_JSON = "due_cards_json"
        const val KEY_STREAK_DAYS = "streak_days"
        private const val KEY_BUBBLE_ENABLED = "bubble_enabled"
        private const val KEY_PENDING_RATINGS_JSON = "pending_ratings_json"
        private const val KEY_SHIELD_ENABLED = "shield_enabled"
        private const val KEY_SHIELD_PACKAGES = "shield_packages"
        private const val KEY_SHIELD_THRESHOLD_MINUTES = "shield_threshold_minutes"
        private const val KEY_SHIELD_ARMED_AT_MS = "shield_armed_at_ms"
        private const val KEY_LAST_NUDGE_MS = "last_nudge_ms"
        private const val KEY_FOCUS_LAST_NUDGE_MS = "focus_last_nudge_ms"
        private const val KEY_POMODORO_ACTIVE = "pomodoro_active"
        private const val KEY_POMODORO_RUNNING = "pomodoro_running"
        private const val KEY_POMODORO_IS_BREAK = "pomodoro_is_break"
        private const val KEY_POMODORO_REMAINING_SEC = "pomodoro_remaining_sec"
        private const val KEY_POMODORO_TOTAL_SEC = "pomodoro_total_sec"
        private const val KEY_POMODORO_END_TIME_MS = "pomodoro_end_time_ms"
        private const val KEY_PENDING_POMODORO_SYNC = "pending_pomodoro_sync"

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var isAppInForeground: Boolean = false
            private set

        @Volatile
        private var activeInstance: StudyBubbleService? = null

        @Volatile
        var ratingListener: ((deckId: String, cardId: String, result: String) -> Unit)? = null

        @Volatile
        var pomodoroActionListener: (() -> Unit)? = null

        fun setAppInForeground(@Suppress("UNUSED_PARAMETER") context: Context, inForeground: Boolean) {
            isAppInForeground = inForeground
            val instance = activeInstance ?: return
            instance.mainHandler.post {
                instance.handleForegroundStateChanged(inForeground)
            }
        }

        fun hasUsageAccessPermission(context: Context): Boolean {
            val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager
                ?: return false
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                appOps.unsafeCheckOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS,
                    Process.myUid(),
                    context.packageName,
                )
            } else {
                @Suppress("DEPRECATION")
                appOps.checkOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS,
                    Process.myUid(),
                    context.packageName,
                )
            }
            return mode == AppOpsManager.MODE_ALLOWED
        }

        data class PomodoroSnapshot(
            val isActive: Boolean,
            val isRunning: Boolean,
            val isBreak: Boolean,
            val remainingSeconds: Int,
            val totalSeconds: Int,
            val endTimeMs: Long?,
        )

        fun saveDueCardsJson(context: Context, cardsJson: String) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_DUE_CARDS_JSON, cardsJson)
                .apply()
        }

        fun readDueCardsJson(context: Context): String {
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_DUE_CARDS_JSON, "[]") ?: "[]"
        }

        fun saveStreakDays(context: Context, streakDays: Int) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(KEY_STREAK_DAYS, streakDays.coerceAtLeast(0))
                .apply()
        }

        fun readStreakDays(context: Context): Int {
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getInt(KEY_STREAK_DAYS, 0)
                .coerceAtLeast(0)
        }

        @Synchronized
        fun readPomodoroSnapshot(context: Context): PomodoroSnapshot {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val isActive = prefs.getBoolean(KEY_POMODORO_ACTIVE, false)
            val isRunning = prefs.getBoolean(KEY_POMODORO_RUNNING, false)
            val isBreak = prefs.getBoolean(KEY_POMODORO_IS_BREAK, false)
            val remainingSeconds = prefs.getInt(KEY_POMODORO_REMAINING_SEC, 0).coerceAtLeast(0)
            val totalSeconds = prefs.getInt(KEY_POMODORO_TOTAL_SEC, 0).coerceAtLeast(0)
            val storedEndTimeMs = prefs.getLong(KEY_POMODORO_END_TIME_MS, 0L)
            return PomodoroSnapshot(
                isActive = isActive,
                isRunning = isRunning,
                isBreak = isBreak,
                remainingSeconds = remainingSeconds,
                totalSeconds = totalSeconds,
                endTimeMs = if (isRunning && storedEndTimeMs > 0L) storedEndTimeMs else null,
            )
        }

        fun refreshPomodoroFromExternalAction() {
            val instance = activeInstance ?: return
            instance.mainHandler.post {
                instance.reloadStateFromPrefs()
                instance.restartPomodoroTicker()
                instance.restartShieldPoller()
            }
        }

        fun refreshCardsFromExternalAction() {
            val instance = activeInstance ?: return
            instance.mainHandler.post {
                instance.reloadStateFromPrefs()
                instance.updateDueCountBadge()
                if (instance.quizOverlayView != null && !instance.isAnimatingOverlay) {
                    instance.isCardFlipped = false
                    instance.renderQuizOverlay()
                }
            }
        }

        fun saveBubbleEnabled(context: Context, enabled: Boolean) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_BUBBLE_ENABLED, enabled)
                .apply()
        }

        fun isBubbleEnabled(context: Context): Boolean {
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_BUBBLE_ENABLED, false)
        }

        fun isShieldEnabled(context: Context): Boolean {
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_SHIELD_ENABLED, false)
        }

        fun saveShieldConfig(
            context: Context,
            enabled: Boolean,
            watchedPackages: List<String>,
            thresholdMinutes: Int,
        ) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_SHIELD_ENABLED, enabled)
                .putStringSet(KEY_SHIELD_PACKAGES, watchedPackages.toSet())
                .putInt(KEY_SHIELD_THRESHOLD_MINUTES, thresholdMinutes.coerceIn(1, 180))
                .putLong(KEY_SHIELD_ARMED_AT_MS, System.currentTimeMillis())
                // Clear stale cooldowns whenever shield config changes so new settings take effect immediately.
                .putLong(KEY_LAST_NUDGE_MS, 0L)
                .putLong(KEY_FOCUS_LAST_NUDGE_MS, 0L)
                .apply()
        }

        @Synchronized
        fun savePomodoroState(
            context: Context,
            isActive: Boolean,
            isRunning: Boolean,
            isBreak: Boolean,
            remainingSeconds: Int,
            totalSeconds: Int,
            endTimeMs: Long?,
            markPendingSync: Boolean = false,
        ) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_POMODORO_ACTIVE, isActive)
                .putBoolean(KEY_POMODORO_RUNNING, isRunning)
                .putBoolean(KEY_POMODORO_IS_BREAK, isBreak)
                .putInt(KEY_POMODORO_REMAINING_SEC, remainingSeconds.coerceAtLeast(0))
                .putInt(KEY_POMODORO_TOTAL_SEC, totalSeconds.coerceAtLeast(0))
                .putLong(KEY_POMODORO_END_TIME_MS, endTimeMs ?: 0L)
                .putBoolean(KEY_PENDING_POMODORO_SYNC, markPendingSync)
                .apply()
        }

        @Synchronized
        fun consumePendingPomodoroState(context: Context): Map<String, Any?>? {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_PENDING_POMODORO_SYNC, false)) {
                return null
            }
            val isActive = prefs.getBoolean(KEY_POMODORO_ACTIVE, false)
            val isRunning = prefs.getBoolean(KEY_POMODORO_RUNNING, false)
            val isBreak = prefs.getBoolean(KEY_POMODORO_IS_BREAK, false)
            val remainingSeconds = prefs.getInt(KEY_POMODORO_REMAINING_SEC, 0).coerceAtLeast(0)
            val totalSeconds = prefs.getInt(KEY_POMODORO_TOTAL_SEC, 0).coerceAtLeast(0)
            val storedEndTimeMs = prefs.getLong(KEY_POMODORO_END_TIME_MS, 0L)
            val endTimeMs: Long? = if (isRunning && storedEndTimeMs > 0L) storedEndTimeMs else null
            prefs.edit().putBoolean(KEY_PENDING_POMODORO_SYNC, false).apply()
            return mapOf(
                "isActive" to isActive,
                "isRunning" to isRunning,
                "isBreak" to isBreak,
                "remainingSeconds" to remainingSeconds,
                "totalSeconds" to totalSeconds,
                "endTimeMs" to endTimeMs,
            )
        }

        @Synchronized
        fun appendPendingRating(
            context: Context,
            deckId: String,
            cardId: String,
            result: String,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val existing = prefs.getString(KEY_PENDING_RATINGS_JSON, "[]") ?: "[]"
            val array = try {
                JSONArray(existing)
            } catch (_: Exception) {
                JSONArray()
            }
            array.put(
                JSONObject()
                    .put("deckId", deckId)
                    .put("cardId", cardId)
                    .put("result", result)
                    .put("ratedAtMs", System.currentTimeMillis()),
            )
            prefs.edit().putString(KEY_PENDING_RATINGS_JSON, array.toString()).apply()
        }

        @Synchronized
        fun consumePendingRatingsJson(context: Context): String {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val existing = prefs.getString(KEY_PENDING_RATINGS_JSON, "[]") ?: "[]"
            prefs.edit().putString(KEY_PENDING_RATINGS_JSON, "[]").apply()
            return existing
        }
    }
}
