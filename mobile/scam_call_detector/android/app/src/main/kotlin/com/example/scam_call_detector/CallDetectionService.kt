package com.example.scam_call_detector

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.os.Build
import android.util.Log
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import kotlinx.coroutines.*

class CallDetectionService : AccessibilityService() {

    companion object {
        private const val TAG = "CallDetection"
        private const val CHANNEL_ID = "scamshield_alerts"
        private const val NOTIFICATION_ID = 1001
        var lastDetectedNumber: String? = null
        var lastDetectedApp: String? = null
        var callState: String = "IDLE"
        var onCallDetected: ((number: String, app: String) -> Unit)? = null
        var onCallEnded: (() -> Unit)? = null
    }

    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        Log.d(TAG, "CallDetectionService connected")

        val info = AccessibilityServiceInfo().apply {
            eventTypes = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or
                         AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED or
                         AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED

            // Watch WhatsApp, regular Phone app, VOIP apps
            packageNames = arrayOf(
                "com.whatsapp",
                "com.whatsapp.w4b",
                "com.android.dialer",
                "com.google.android.dialer",
                "com.android.incallui",
                "com.skype.raider",
                "com.telegram.messenger",
                "org.telegram.messenger",
                "com.facebook.orca",
                "com.imo.android.imoim"
            )

            feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
            notificationTimeout = 100
        }

        serviceInfo = info
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        event ?: return

        when (event.eventType) {
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED -> {
                handleWindowChange(event)
            }
            AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED -> {
                handleNotification(event)
            }
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ScamShield Alerts",
                NotificationManager.IMPORTANCE_HIGH // HIGH = heads-up popup
            ).apply {
                description = "Scam call alerts and warnings"
                enableVibration(true)
                setShowBadge(true)
            }
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(channel)
        }
    }

    private fun showScamAlertNotification(number: String, app: String, risk: String, category: String) {
        val intent = packageManager.getLaunchIntentForPackage("com.example.scam_call_detector")
        intent?.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP

        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val title = when (risk) {
            "SCAM" -> "🚨 SCAM CALL DETECTED"
            "SPAM" -> "⚠️ SPAM CALL DETECTED"
            else -> "✅ Call appears safe"
        }

        val body = when (risk) {
            "SCAM" -> "Incoming $app call from $number\nCategory: $category\nDo NOT share any personal information!"
            "SPAM" -> "Incoming $app call from $number\nCategory: $category\nBe cautious with this caller."
            else -> "Incoming $app call from $number\nNo scam indicators found."
        }

        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(false)
            .setOngoing(false)
            .setContentIntent(pendingIntent)
            .setVibrate(longArrayOf(0, 300, 200, 300))
            .setFullScreenIntent(pendingIntent, true) // Heads-up popup even when screen off
            .build()

        try {
            NotificationManagerCompat.from(this).notify(NOTIFICATION_ID, notification)
        } catch (e: Exception) {
            Log.e(TAG, "Notification error: ${e.message}")
        }
    }

    private fun dismissAlertNotification() {
        try {
            NotificationManagerCompat.from(this).cancel(NOTIFICATION_ID)
        } catch (_: Exception) {}
    }

    private fun checkNumberAndNotify(number: String, app: String) {
        // Show a "checking" notification immediately
        val checkingNotif = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_search)
            .setContentTitle("🔍 Checking caller...")
            .setContentText("$app call - $number")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(false)
            .build()
        
        try {
            NotificationManagerCompat.from(this).notify(NOTIFICATION_ID, checkingNotif)
        } catch (_: Exception) {}

        // Start background check
        scope.launch {
            try {
                val result = checkNumberWithBackend(number)
                val risk = result["status"] as? String ?: "UNKNOWN"
                val category = result["category"] as? String ?: "Unknown"

                withContext(Dispatchers.Main) {
                    showScamAlertNotification(number, app, risk, category)
                    
                    // Also notify Flutter if app is in foreground
                    onCallDetected?.invoke(number, app)
                }
            } catch (e: Exception) {
                Log.e(TAG, "Backend check error: ${e.message}")
                withContext(Dispatchers.Main) {
                    showScamAlertNotification(number, app, "UNKNOWN", "Offline")
                }
            }
        }
    }

    private suspend fun checkNumberWithBackend(number: String): Map<String, Any> {
        return try {
            val url = java.net.URL("https://kilogram-surfboard-senate.ngrok-free.dev/check-number")
            val conn = url.openConnection() as java.net.HttpURLConnection
            conn.requestMethod = "POST"
            conn.setRequestProperty("Content-Type", "application/json")
            conn.doOutput = true
            conn.connectTimeout = 8000
            conn.readTimeout = 8000

            val json = """{"phone_number": "$number"}"""
            conn.outputStream.write(json.toByteArray())

            val response = conn.inputStream.bufferedReader().readText()
            conn.disconnect()

            // Parse JSON with basic methods
            val status = Regex(""""status"\s*:\s*"([^"]+)""").find(response)?.groupValues?.get(1) ?: "UNKNOWN"
            val category = Regex(""""category"\s*:\s*"([^"]+)""").find(response)?.groupValues?.get(1) ?: "Unknown"
            
            mapOf("status" to status, "category" to category)
        } catch (e: Exception) {
            Log.e(TAG, "Backend error: ${e.message}")
            mapOf("status" to "UNKNOWN", "category" to "Offline")
        }
    }

    private fun handleWindowChange(event: AccessibilityEvent) {
        val packageName = event.packageName?.toString() ?: return
        val className = event.className?.toString() ?: ""

        Log.d(TAG, "Window: $packageName / $className")

        // Detect incoming call screen
        if (className.contains("InCallActivity") || 
            className.contains("CallActivity") ||
            className.contains("InCallScreen") ||
            className.contains("incall") ||
            className.contains("CallerInfoActivity")) {
            
            callState = "INCOMING_CALL"
            val node = event.source?.let { it as? AccessibilityNodeInfo }
            if (node != null) extractPhoneNumber(node)
            return
        }

        // Detect WhatsApp call screen
        if (packageName.contains("whatsapp") && 
            (className.contains("CallActivity") || className.contains("VoiceCall") || className.contains("CallFragment"))) {
            
            if (callState == "INCOMING_CALL") return // Already detected
            callState = "INCOMING_CALL"
            lastDetectedApp = "whatsapp"
            
            val node = event.source?.let { it as? AccessibilityNodeInfo }
            if (node != null) extractWhatsAppCallerInfo(node)
            return
        }

        // Detect WhatsApp incoming call notification panel
        if (packageName.contains("whatsapp") && 
            className.contains("NotificationBanner")) {
            
            if (callState == "INCOMING_CALL") return
            callState = "INCOMING_CALL"
            lastDetectedApp = "whatsapp"
            
            val node = event.source?.let { it as? AccessibilityNodeInfo }
            if (node != null) extractWhatsAppCallerInfo(node)
        }

        // Detect call ended - phone app gone
        if (callState == "INCOMING_CALL" && 
            !packageName.contains("whatsapp") && 
            !className.contains("Call") && 
            !className.contains("incall")) {
            
            // Wait a bit before deciding call ended
            scope.launch {
                delay(2000)
                if (callState == "INCOMING_CALL") {
                    callState = "IDLE"
                    dismissAlertNotification()
                    onCallEnded?.invoke()
                }
            }
        }
    }

    private fun handleNotification(event: AccessibilityEvent) {
        val packageName = event.packageName?.toString() ?: return
        val text = event.text?.joinToString(" ") ?: ""

        Log.d(TAG, "Notification: $packageName - $text")

        // Detect WhatsApp incoming call notification
        if (packageName.contains("whatsapp") && 
            (text.contains("incoming call") || text.contains("Voice call") || text.contains("Video call") || text.contains("Audio call"))) {
            
            if (callState == "INCOMING_CALL") return
            callState = "INCOMING_CALL"
            lastDetectedApp = "whatsapp"
            
            // Try to extract number from notification text
            val numberMatch = Regex("""[\+]?[\d\s\-\(\)]{7,15}""").find(text)
            if (numberMatch != null) {
                lastDetectedNumber = numberMatch.value.trim()
                checkNumberAndNotify(lastDetectedNumber!!, "WhatsApp")
            } else {
                // No number found - use contact name or unknown
                val words = text.split(" ")
                val name = words.firstOrNull { it.length > 2 && !it.contains("@") }
                lastDetectedNumber = name ?: "WhatsApp caller"
                checkNumberAndNotify(lastDetectedNumber!!, "WhatsApp")
            }
        }

        // Detect regular phone call notification
        if (packageName == "com.android.dialer" || packageName == "com.google.android.dialer") {
            if (text.contains("Incoming call") || text.contains("Missed call") || text.contains("Calls")) {
                if (callState == "INCOMING_CALL") return
                callState = "INCOMING_CALL"
                lastDetectedApp = "phone"
                
                val numberMatch = Regex("""[\+]?[\d\s\-\(\)]{7,15}""").find(text)
                if (numberMatch != null) {
                    lastDetectedNumber = numberMatch.value.trim()
                    checkNumberAndNotify(lastDetectedNumber!!, "Phone")
                }
            }
        }
    }

    private fun extractPhoneNumber(node: AccessibilityNodeInfo) {
        try {
            val text = node.text?.toString() ?: ""
            val numberMatch = Regex("""[\+]?[\d\s\-\(\)]{7,15}""").find(text)
            if (numberMatch != null && lastDetectedNumber == null) {
                lastDetectedNumber = numberMatch.value.trim()
                checkNumberAndNotify(lastDetectedNumber!!, "Phone")
                return
            }

            // Search children
            for (i in 0 until node.childCount) {
                val child = node.getChild(i) ?: continue
                extractPhoneNumber(child)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error extracting phone number: ${e.message}")
        }
    }

    private fun extractWhatsAppCallerInfo(node: AccessibilityNodeInfo) {
        try {
            val text = node.text?.toString() ?: ""
            
            // Look for contact name (first large text in WhatsApp call UI)
            if (text.length in 3..50 && !text.contains("@") && lastDetectedNumber == null) {
                lastDetectedNumber = text
                checkNumberAndNotify(lastDetectedNumber!!, "WhatsApp")
                return
            }

            // Look for phone numbers
            val numberMatch = Regex("""[\+]?[\d\s\-\(\)]{7,15}""").find(text)
            if (numberMatch != null && lastDetectedNumber == null) {
                lastDetectedNumber = numberMatch.value.trim()
                checkNumberAndNotify(lastDetectedNumber!!, "WhatsApp")
                return
            }

            // Search children
            for (i in 0 until node.childCount) {
                val child = node.getChild(i) ?: continue
                extractWhatsAppCallerInfo(child)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error extracting WhatsApp info: ${e.message}")
        }
    }

    override fun onInterrupt() {
        Log.d(TAG, "CallDetectionService interrupted")
    }

    override fun onDestroy() {
        super.onDestroy()
        scope.cancel()
        dismissAlertNotification()
        Log.d(TAG, "CallDetectionService destroyed")
        callState = "IDLE"
        lastDetectedNumber = null
        lastDetectedApp = null
    }
}