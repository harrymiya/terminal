package dev.remote.terminal.jarvis.watcher

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import dev.remote.terminal.MainActivity
import dev.remote.terminal.R
import dev.remote.terminal.data.LocalStore
import dev.remote.terminal.jarvis.coordinator.JarvisCoordinator
import dev.remote.terminal.ssh.AutoConfirmEngine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch

internal data class WatchAlert(val sessionId: String, val message: String)

internal object WatchNotifications {
    const val SESSION_EXTRA = "dev.remote.terminal.WATCH_SESSION"
    private const val CHANNEL = "workspace_watch"
    private const val NOTIFICATION_ID = 4019
    private val scope = CoroutineScope(Dispatchers.Main.immediate + SupervisorJob())
    private var appContext: Context? = null
    private val postedSessions = mutableSetOf<String>()
    private val _alerts = MutableSharedFlow<WatchAlert>(extraBufferCapacity = 32)
    val alerts = _alerts.asSharedFlow()

    fun init(context: Context) {
        appContext = context.applicationContext
    }

    fun report(sessionId: String, workspace: String, phase: WorkspaceTaskPhase) {
        val message = "$workspace ${phase.summary}。"
        _alerts.tryEmit(WatchAlert(sessionId, message))
        val context = appContext ?: return
        postNotification(context, sessionId, workspace, phase.summary)
        scope.launch {
            if (!LocalStore(context).loadJarvisWatchSpeakEnabled() || !hasBluetoothOutput(context) ||
                !JarvisCoordinator.speakWatchUpdate(message)) {
                ringAndVibrate(context)
            }
        }
    }

    private fun postNotification(context: Context, id: String, workspace: String, status: String) {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "工作区监工", NotificationManager.IMPORTANCE_LOW))
        val intent = Intent(context, MainActivity::class.java)
            .setAction("$SESSION_EXTRA.$id")
            .putExtra(SESSION_EXTRA, id)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val openSession = PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_terminal_notification)
            .setContentTitle(workspace)
            .setContentText(status)
            .setContentIntent(openSession)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .build()
        runCatching {
            manager.notify(id, NOTIFICATION_ID, notification)
            postedSessions.add(id)
        }
    }

    private fun hasBluetoothOutput(context: Context): Boolean {
        val audio = context.getSystemService(AudioManager::class.java) ?: return false
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                it.type == AudioDeviceInfo.TYPE_HEARING_AID
        }
    }

    private fun ringAndVibrate(context: Context) {
        val mode = context.getSystemService(AudioManager::class.java)?.ringerMode ?: return
        if (mode == AudioManager.RINGER_MODE_NORMAL) AutoConfirmEngine.playStallRingtone()
        if (mode == AudioManager.RINGER_MODE_SILENT) return
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
        vibrator?.vibrate(VibrationEffect.createOneShot(350, VibrationEffect.DEFAULT_AMPLITUDE))
    }

    fun reset() {
        scope.coroutineContext.cancelChildren()
        val manager = appContext?.getSystemService(NotificationManager::class.java)
        postedSessions.forEach { manager?.cancel(it, NOTIFICATION_ID) }
        postedSessions.clear()
    }
}
