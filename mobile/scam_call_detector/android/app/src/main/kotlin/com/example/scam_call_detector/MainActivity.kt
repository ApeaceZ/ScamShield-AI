package com.example.scam_call_detector

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.*
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.annotation.NonNull
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity: FlutterActivity() {

    private val AUDIO_CHANNEL = "scamshield/audio"
    private val CALL_DETECTION_CHANNEL = "scamshield/call_detection"

    private var isRecording = false
    private var audioRecord: AudioRecord? = null
    private var recordingThread: Thread? = null

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Audio recording channel
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AUDIO_CHANNEL
        ).setMethodCallHandler { call, result ->

            when (call.method) {

                "startCallCapture" -> {

                    if (
                        ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.RECORD_AUDIO
                        ) != PackageManager.PERMISSION_GRANTED
                    ) {

                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            1001
                        )

                        result.error(
                            "PERMISSION",
                            "Microphone permission missing",
                            null
                        )

                        return@setMethodCallHandler
                    }

                    startCapture()

                    result.success("started")
                }

                "stopCallCapture" -> {

                    stopCapture()

                    result.success("stopped")
                }

                else -> result.notImplemented()
            }
        }

        // Call detection channel
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CALL_DETECTION_CHANNEL
        ).setMethodCallHandler { call, result ->

            when (call.method) {

                "ping" -> {
                    result.success(true)
                }

                "openAccessibilitySettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }

                "openSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_SETTINGS)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }

                "startMonitoring" -> {
                    // Monitoring is handled by the AccessibilityService
                    // This just confirms the service is set up
                    result.success(true)
                }

                "stopMonitoring" -> {
                    result.success(true)
                }

                "isAccessibilityServiceEnabled" -> {
                    val enabled = isAccessibilityServiceEnabled()
                    result.success(enabled)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun isAccessibilityServiceEnabled(): Boolean {
        val service = "${packageName}/${CallDetectionService::class.java.canonicalName}"
        try {
            val enabledServices = Settings.Secure.getString(
                contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
            )
            return enabledServices?.contains(service) == true
        } catch (e: Exception) {
            return false
        }
    }

    private fun startCapture() {

        if (isRecording) return

        val sampleRate = 16000

        val channelConfig = AudioFormat.CHANNEL_IN_MONO

        val audioFormat = AudioFormat.ENCODING_PCM_16BIT

        val bufferSize = AudioRecord.getMinBufferSize(
            sampleRate,
            channelConfig,
            audioFormat
        )

        val source = MediaRecorder.AudioSource.VOICE_COMMUNICATION

        audioRecord = AudioRecord(
            source,
            sampleRate,
            channelConfig,
            audioFormat,
            bufferSize
        )

        val file = File(
            cacheDir,
            "call_audio.pcm"
        )

        val outputStream = FileOutputStream(file)

        audioRecord?.startRecording()

        isRecording = true

        recordingThread = Thread {

            val buffer = ByteArray(bufferSize)

            while (isRecording) {

                val read = audioRecord?.read(
                    buffer,
                    0,
                    buffer.size
                ) ?: 0

                if (read > 0) {

                    outputStream.write(buffer, 0, read)
                }
            }

            outputStream.flush()
            outputStream.close()

        }

        recordingThread?.start()
    }

    private fun stopCapture() {

        isRecording = false

        try {
            audioRecord?.stop()
        } catch (_: Exception) {}

        try {
            audioRecord?.release()
        } catch (_: Exception) {}

        audioRecord = null

        recordingThread = null
    }
}
