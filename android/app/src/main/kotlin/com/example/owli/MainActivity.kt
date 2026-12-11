package com.example.owli

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

/**
 * Owli's Android entry point hosting Flutter and bridging native capabilities
 * over `MethodChannel`:
 * - `com.example.owli/process_text`: Android text-selection capture (`ACTION_PROCESS_TEXT`).
 * - `com.example.owli/study_bubble`: Floating Study Bubble, 3-state Doomscroll
 *   Shield, Pomodoro notification/overlay sync, and Home Screen widget updates.
 * - `com.example.owli/sound`: Native [OwliSoundManager] (`SoundPool`) audio &
 *   Sound & Haptics preference persistence.
 */
class MainActivity : FlutterActivity() {
    private val pdfExecutor = Executors.newSingleThreadExecutor()
    private var processTextChannel: MethodChannel? = null
    private var studyBubbleChannel: MethodChannel? = null
    private var soundChannel: MethodChannel? = null
    private var pendingProcessText: String? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var pendingPostPomodoroAfterPermission: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        OwliSoundManager.preload(this)
        captureProcessText(intent, notifyFlutter = false)
    }

    override fun onResume() {
        super.onResume()
        StudyBubbleService.setAppInForeground(this, true)
    }

    override fun onPause() {
        StudyBubbleService.setAppInForeground(this, false)
        super.onPause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureProcessText(intent, notifyFlutter = true)
    }

    override fun onDestroy() {
        processTextChannel?.setMethodCallHandler(null)
        processTextChannel = null
        StudyBubbleService.ratingListener = null
        StudyBubbleService.pomodoroActionListener = null
        pendingNotificationPermissionResult = null
        pendingPostPomodoroAfterPermission = false
        studyBubbleChannel?.setMethodCallHandler(null)
        studyBubbleChannel = null
        soundChannel?.setMethodCallHandler(null)
        soundChannel = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_POST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val pendingResult = pendingNotificationPermissionResult
            pendingNotificationPermissionResult = null
            pendingResult?.success(granted)

            val shouldPostPomodoro = pendingPostPomodoroAfterPermission
            pendingPostPomodoroAfterPermission = false
            if (granted) {
                val snapshot = StudyBubbleService.readPomodoroSnapshot(this)
                if (snapshot.isActive && (shouldPostPomodoro || snapshot.isRunning)) {
                    PomodoroNotificationManager.updateFromState(
                        context = this,
                        isActive = snapshot.isActive,
                        isRunning = snapshot.isRunning,
                        isBreak = snapshot.isBreak,
                        remainingSeconds = snapshot.remainingSeconds,
                        totalSeconds = snapshot.totalSeconds,
                        endTimeMs = snapshot.endTimeMs,
                    )
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "owli/pdf_ocr",
        ).setMethodCallHandler { call, result ->
            if (call.method != "renderPdfPages") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            if (path.isNullOrBlank()) {
                result.error("invalid_pdf", "The selected PDF path is unavailable.", null)
                return@setMethodCallHandler
            }

            pdfExecutor.execute {
                try {
                    val paths = renderPdfPages(path)
                    runOnUiThread { result.success(paths) }
                } catch (error: Exception) {
                    runOnUiThread {
                        result.error(
                            "pdf_render_failed",
                            error.message ?: "Could not render this PDF.",
                            null,
                        )
                    }
                }
            }
        }

        processTextChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PROCESS_TEXT_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialProcessText" -> {
                        val text = pendingProcessText
                        pendingProcessText = null
                        result.success(text)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        studyBubbleChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            STUDY_BUBBLE_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermissions" -> {
                        result.success(
                            mapOf(
                                "overlayGranted" to Settings.canDrawOverlays(this@MainActivity),
                                "usageAccessGranted" to
                                    StudyBubbleService.hasUsageAccessPermission(this@MainActivity),
                                "notificationsGranted" to isNotificationPermissionGranted(),
                            ),
                        )
                    }
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                            isNotificationPermissionGranted()
                        ) {
                            result.success(true)
                            return@setMethodCallHandler
                        }
                        pendingNotificationPermissionResult?.success(false)
                        pendingNotificationPermissionResult = result
                        ActivityCompat.requestPermissions(
                            this@MainActivity,
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            REQUEST_CODE_POST_NOTIFICATIONS,
                        )
                    }
                    "requestOverlayPermission" -> {
                        val overlayIntent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName"),
                        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(overlayIntent)
                        result.success(true)
                    }
                    "requestUsageAccessPermission" -> {
                        val usageIntent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(usageIntent)
                        result.success(true)
                    }
                    "startBubble" -> {
                        if (!Settings.canDrawOverlays(this@MainActivity)) {
                            Log.w(
                                SHIELD_LOG_TAG,
                                "startBubble aborted: SYSTEM_ALERT_WINDOW overlay permission missing.",
                            )
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val cardsJson = call.argument<String>("cardsJson")
                        if (cardsJson != null) {
                            StudyBubbleService.saveDueCardsJson(this@MainActivity, cardsJson)
                            OwliFlashcardWidgetProvider.refreshAllWidgets(this@MainActivity)
                        }
                        val enabled = call.argument<Boolean>("shieldEnabled")
                        val packages = call.argument<List<String>>("watchedPackages")
                        val threshold = call.argument<Int>("thresholdMinutes")
                        if (enabled != null && packages != null && threshold != null) {
                            StudyBubbleService.saveShieldConfig(
                                this@MainActivity,
                                enabled = enabled,
                                watchedPackages = packages,
                                thresholdMinutes = threshold,
                            )
                        }
                        StudyBubbleService.saveBubbleEnabled(this@MainActivity, true)
                        startStudyBubbleService(StudyBubbleService.ACTION_START)
                        result.success(true)
                    }
                    "stopBubble" -> {
                        StudyBubbleService.saveBubbleEnabled(this@MainActivity, false)
                        if (StudyBubbleService.isRunning &&
                            StudyBubbleService.isShieldEnabled(this@MainActivity)
                        ) {
                            Log.d(
                                SHIELD_LOG_TAG,
                                "stopBubble: hiding resting bubble while keeping Doomscroll Shield active.",
                            )
                            startStudyBubbleService(StudyBubbleService.ACTION_REFRESH_DATA)
                        } else {
                            val stopIntent = Intent(this@MainActivity, StudyBubbleService::class.java)
                            stopService(stopIntent)
                        }
                        result.success(true)
                    }
                    "isBubbleRunning" -> {
                        result.success(
                            StudyBubbleService.isRunning &&
                                StudyBubbleService.isBubbleEnabled(this@MainActivity),
                        )
                    }
                    "syncDueCards" -> {
                        val cardsJson = call.argument<String>("cardsJson") ?: "[]"
                        StudyBubbleService.saveDueCardsJson(this@MainActivity, cardsJson)
                        OwliFlashcardWidgetProvider.refreshAllWidgets(this@MainActivity)
                        if (StudyBubbleService.isRunning) {
                            startStudyBubbleService(StudyBubbleService.ACTION_REFRESH_DATA)
                        }
                        result.success(true)
                    }
                    "syncWidgetData" -> {
                        val cardsJson = call.argument<String>("cardsJson")
                        if (cardsJson != null) {
                            StudyBubbleService.saveDueCardsJson(this@MainActivity, cardsJson)
                        }
                        val streakDays = call.argument<Int>("streakDays")
                        if (streakDays != null) {
                            StudyBubbleService.saveStreakDays(this@MainActivity, streakDays)
                        }
                        OwliFlashcardWidgetProvider.refreshAllWidgets(this@MainActivity)
                        if (cardsJson != null && StudyBubbleService.isRunning) {
                            startStudyBubbleService(StudyBubbleService.ACTION_REFRESH_DATA)
                        }
                        result.success(true)
                    }
                    "updateShieldConfig" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val packages = call.argument<List<String>>("watchedPackages") ?: emptyList()
                        val threshold = call.argument<Int>("thresholdMinutes") ?: 15
                        StudyBubbleService.saveShieldConfig(
                            this@MainActivity,
                            enabled = enabled,
                            watchedPackages = packages,
                            thresholdMinutes = threshold,
                        )
                        val overlayGranted = Settings.canDrawOverlays(this@MainActivity)
                        val usageGranted = StudyBubbleService.hasUsageAccessPermission(this@MainActivity)
                        Log.d(
                            SHIELD_LOG_TAG,
                            "updateShieldConfig: enabled=$enabled, packages=$packages, " +
                                "threshold=${threshold}m, overlayGranted=$overlayGranted, " +
                                "usageAccessGranted=$usageGranted, " +
                                "serviceRunning=${StudyBubbleService.isRunning}",
                        )
                        if (enabled) {
                            if (overlayGranted) {
                                val nextAction = if (StudyBubbleService.isRunning) {
                                    StudyBubbleService.ACTION_REFRESH_DATA
                                } else {
                                    StudyBubbleService.ACTION_START_SHIELD
                                }
                                startStudyBubbleService(nextAction)
                                result.success(true)
                            } else {
                                Log.w(
                                    SHIELD_LOG_TAG,
                                    "Doomscroll Shield enabled in config, but overlay permission is missing.",
                                )
                                result.success(false)
                            }
                        } else {
                            if (StudyBubbleService.isRunning) {
                                if (StudyBubbleService.isBubbleEnabled(this@MainActivity)) {
                                    startStudyBubbleService(StudyBubbleService.ACTION_REFRESH_DATA)
                                } else {
                                    stopService(Intent(this@MainActivity, StudyBubbleService::class.java))
                                }
                            }
                            result.success(true)
                        }
                    }
                    "syncPomodoroState" -> {
                        val isActive = call.argument<Boolean>("isActive") ?: false
                        val isRunning = call.argument<Boolean>("isRunning") ?: false
                        val isBreak = call.argument<Boolean>("isBreak") ?: false
                        val remainingSeconds = call.argument<Int>("remainingSeconds") ?: 0
                        val totalSeconds = call.argument<Int>("totalSeconds") ?: 0
                        val endTimeMs = call.argument<Number>("endTimeMs")?.toLong()
                        StudyBubbleService.savePomodoroState(
                            this@MainActivity,
                            isActive = isActive,
                            isRunning = isRunning,
                            isBreak = isBreak,
                            remainingSeconds = remainingSeconds,
                            totalSeconds = totalSeconds,
                            endTimeMs = endTimeMs,
                        )
                        if (isActive &&
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            !isNotificationPermissionGranted()
                        ) {
                            pendingPostPomodoroAfterPermission = true
                            ActivityCompat.requestPermissions(
                                this@MainActivity,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                REQUEST_CODE_POST_NOTIFICATIONS,
                            )
                        } else {
                            PomodoroNotificationManager.updateFromState(
                                this@MainActivity,
                                isActive = isActive,
                                isRunning = isRunning,
                                isBreak = isBreak,
                                remainingSeconds = remainingSeconds,
                                totalSeconds = totalSeconds,
                                endTimeMs = endTimeMs,
                            )
                        }
                        if (StudyBubbleService.isRunning) {
                            startStudyBubbleService(StudyBubbleService.ACTION_REFRESH_DATA)
                        }
                        result.success(true)
                    }
                    "triggerTestNudge" -> {
                        if (!Settings.canDrawOverlays(this@MainActivity)) {
                            Log.w(
                                SHIELD_LOG_TAG,
                                "triggerTestNudge aborted: SYSTEM_ALERT_WINDOW overlay permission missing.",
                            )
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        Log.d(SHIELD_LOG_TAG, "triggerTestNudge requested from Flutter.")
                        startStudyBubbleService(StudyBubbleService.ACTION_TRIGGER_TEST_NUDGE)
                        result.success(true)
                    }
                    "consumePendingRatings" -> {
                        result.success(
                            StudyBubbleService.consumePendingRatingsJson(this@MainActivity),
                        )
                    }
                    "consumePendingPomodoroState" -> {
                        result.success(
                            StudyBubbleService.consumePendingPomodoroState(this@MainActivity),
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        }

        soundChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SOUND_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        val sound = call.argument<String>("sound")
                        if (!sound.isNullOrBlank()) {
                            OwliSoundManager.play(this@MainActivity, sound)
                        }
                        result.success(true)
                    }
                    "preview" -> {
                        val sound = call.argument<String>("sound")
                        if (!sound.isNullOrBlank()) {
                            OwliSoundManager.playPreview(this@MainActivity, sound)
                        }
                        result.success(true)
                    }
                    "getSettings" -> {
                        result.success(OwliSoundManager.getSettings(this@MainActivity))
                    }
                    "updateSettings" -> {
                        OwliSoundManager.updateSettings(
                            context = this@MainActivity,
                            masterEnabled = call.argument<Boolean>("masterEnabled"),
                            hapticsEnabled = call.argument<Boolean>("hapticsEnabled"),
                            volume = call.argument<Number>("volume")?.toFloat(),
                            cardFlip = call.argument<Boolean>("cardFlip"),
                            mastery = call.argument<Boolean>("mastery"),
                            pomodoro = call.argument<Boolean>("pomodoro"),
                            mascot = call.argument<Boolean>("mascot"),
                        )
                        result.success(true)
                    }
                    "setEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        OwliSoundManager.setEnabled(this@MainActivity, enabled)
                        result.success(true)
                    }
                    "isEnabled" -> {
                        result.success(OwliSoundManager.isEnabled(this@MainActivity))
                    }
                    else -> result.notImplemented()
                }
            }
        }

        StudyBubbleService.ratingListener = { _, _, _ ->
            runOnUiThread {
                studyBubbleChannel?.invokeMethod("onRatingsUpdated", null)
            }
        }

        StudyBubbleService.pomodoroActionListener = {
            runOnUiThread {
                studyBubbleChannel?.invokeMethod("onPomodoroAction", null)
            }
        }
    }

    private fun isNotificationPermissionGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun startStudyBubbleService(action: String) {
        val serviceIntent = Intent(this, StudyBubbleService::class.java).apply {
            this.action = action
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(serviceIntent)
        } else {
            startService(serviceIntent)
        }
    }

    private fun captureProcessText(intent: Intent?, notifyFlutter: Boolean) {
        if (intent == null || intent.action != Intent.ACTION_PROCESS_TEXT) return
        val rawText = intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)
            ?.toString()
            ?.trim()
        // Clear extra immediately to avoid replaying stale captures on relaunch.
        intent.removeExtra(Intent.EXTRA_PROCESS_TEXT)
        if (rawText.isNullOrEmpty()) return

        val boundedText = if (rawText.length > MAX_PROCESS_TEXT_LENGTH) {
            rawText.substring(0, MAX_PROCESS_TEXT_LENGTH)
        } else {
            rawText
        }

        val channel = processTextChannel
        if (notifyFlutter && channel != null) {
            pendingProcessText = null
            runOnUiThread {
                channel.invokeMethod("onProcessTextReceived", boundedText)
            }
        } else {
            pendingProcessText = boundedText
        }
    }

    private fun renderPdfPages(path: String): List<String> {
        val input = File(path).canonicalFile
        require(input.isFile) { "The selected PDF could not be found." }
        require(input.length() <= MAX_PDF_BYTES) { "PDF files must be 12 MB or smaller." }

        val descriptor = ParcelFileDescriptor.open(
            input,
            ParcelFileDescriptor.MODE_READ_ONLY,
        )
        val renderer = PdfRenderer(descriptor)
        val outputFiles = mutableListOf<File>()
        try {
            require(renderer.pageCount in 1..MAX_PAGES) {
                "Choose a PDF with 1 to $MAX_PAGES pages."
            }

            for (index in 0 until renderer.pageCount) {
                val page = renderer.openPage(index)
                try {
                    val longestSide = max(page.width, page.height).toFloat()
                    val scale = min(2f, MAX_BITMAP_SIDE / longestSide)
                    val width = max(1, (page.width * scale).toInt())
                    val height = max(1, (page.height * scale).toInt())
                    val bitmap = Bitmap.createBitmap(
                        width,
                        height,
                        Bitmap.Config.ARGB_8888,
                    )
                    try {
                        Canvas(bitmap).drawColor(Color.WHITE)
                        page.render(
                            bitmap,
                            null,
                            null,
                            PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY,
                        )
                        val output = File.createTempFile(
                            "owli_pdf_page_",
                            ".jpg",
                            cacheDir,
                        )
                        FileOutputStream(output).use { stream ->
                            check(bitmap.compress(Bitmap.CompressFormat.JPEG, 92, stream)) {
                                "Could not prepare a PDF page for text recognition."
                            }
                        }
                        outputFiles.add(output)
                    } finally {
                        bitmap.recycle()
                    }
                } finally {
                    page.close()
                }
            }
            return outputFiles.map { it.absolutePath }
        } catch (error: Exception) {
            outputFiles.forEach { it.delete() }
            throw error
        } finally {
            renderer.close()
            descriptor.close()
        }
    }

    companion object {
        private const val MAX_PDF_BYTES = 12L * 1024L * 1024L
        private const val MAX_PAGES = 30
        private const val MAX_BITMAP_SIDE = 1800f
        private const val PROCESS_TEXT_CHANNEL = "com.example.owli/process_text"
        private const val STUDY_BUBBLE_CHANNEL = "com.example.owli/study_bubble"
        private const val SOUND_CHANNEL = "com.example.owli/sound"
        private const val SHIELD_LOG_TAG = "OwliShield"
        private const val MAX_PROCESS_TEXT_LENGTH = 8000
        private const val REQUEST_CODE_POST_NOTIFICATIONS = 4215
    }
}
