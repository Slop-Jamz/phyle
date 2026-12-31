package app.phyle

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

private const val RUNNING = 1
private const val ALERT = 2
private const val RUNNING_CHANNEL = "transfers"
private const val ALERT_CHANNEL = "incoming"
private const val LONGEST = 6 * 60 * 60 * 1000L // Android's own limit

/**
 * Keeps Phyle running while files move, or for a while after its Receive
 * screen was left. The work itself is done by the app; what the notifications
 * say is decided in lib/android_background.dart.
 */
class TransferService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.action?.let { onAction?.invoke(it, intent.getIntExtra("id", 0)) }
        val status = latest
        if (status == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            startForeground(
                RUNNING, running(this, status), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
            stayAwake()
        } catch (e: Exception) { // not allowed now, or the daily limit is used up
            refused = true
            stopSelf()
        }
        return START_NOT_STICKY
    }

    @Suppress("DEPRECATION")
    private fun stayAwake() {
        if (wakeLock != null) return
        wakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "phyle:transfer")
            .apply { acquire(LONGEST) }
        // Retired in Android 14, which has no such lock for a dark screen.
        if (Build.VERSION.SDK_INT >= 34) return
        wifiLock = applicationContext.getSystemService(WifiManager::class.java)
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "phyle:transfer")
            .apply { acquire() }
    }

    /** Android 15 and newer: the daily limit is used up. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        refused = true
        stopSelf()
    }

    /** Swiped away from the recent apps, which ends the app's work. */
    override fun onTaskRemoved(rootIntent: Intent?) = hide()

    override fun onDestroy() {
        wakeLock?.takeIf { it.isHeld }?.release()
        wifiLock?.takeIf { it.isHeld }?.release()
        instance = null
        super.onDestroy()
    }

    companion object {
        private var instance: TransferService? = null
        private var latest: Map<*, *>? = null

        /** Android said no; asking again only helps once the app is open. */
        var refused = false

        /** A button on a notification. */
        var onAction: ((String, Int) -> Unit)? = null

        fun show(context: Context, status: Map<*, *>) {
            latest = status
            val service = instance
            if (service != null) {
                manager(service).notify(RUNNING, running(service, status))
            } else if (!refused) {
                try {
                    context.startService(Intent(context, TransferService::class.java))
                } catch (e: IllegalStateException) { // too long in the background
                    refused = true
                }
            }
        }

        fun hide() {
            latest = null
            instance?.stopSelf()
        }

        fun alert(context: Context, alert: Map<*, *>?) {
            if (alert == null) {
                manager(context).cancel(ALERT)
                return
            }
            val offer = alert["id"] as Int?
            val notification = Notification.Builder(context, channel(context, ALERT_CHANNEL))
                .setSmallIcon(R.drawable.ic_notification)
                .setColor(0xFF0B66D0.toInt())
                .setContentTitle(alert["title"] as String)
                .setContentText(alert["text"] as String)
                .setContentIntent(open(context))
                .setAutoCancel(true)
                .setGroup(ALERT_CHANNEL) // or Android stacks the two, hiding Accept
                .setCategory(Notification.CATEGORY_STATUS)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
            if (offer != null) {
                notification
                    .setCategory(Notification.CATEGORY_MESSAGE)
                    .addAction(button(context, "Decline", "decline", offer))
                    .addAction(button(context, "Accept", "accept", offer, unlock = true))
            }
            manager(context).notify(ALERT, notification.build())
        }

        private fun running(context: Context, status: Map<*, *>): Notification {
            val percent = status["percent"] as Int?
            val button = status["button"] as String?
            return Notification.Builder(context, channel(context, RUNNING_CHANNEL))
                .setSmallIcon(R.drawable.ic_notification)
                .setColor(0xFF0B66D0.toInt())
                .setContentTitle(status["title"] as String)
                .setContentText(status["text"] as String)
                .setContentIntent(open(context))
                .setOngoing(true)
                .setGroup(RUNNING_CHANNEL)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .apply {
                    if (status["busy"] == true) setProgress(100, percent ?: 0, percent == null)
                    if (button != null) addAction(button(context, button, button.lowercase(), 0))
                    if (Build.VERSION.SDK_INT >= 31) {
                        setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                    }
                }
                .build()
        }

        private fun button(
            context: Context, label: String, action: String, id: Int, unlock: Boolean = false,
        ): Notification.Action {
            val intent = Intent(context, TransferService::class.java)
                .setAction(action)
                .setData(Uri.parse("phyle:$action/$id")) // one per offer
                .putExtra("id", id)
            val pending = PendingIntent.getService(
                context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val icon = Icon.createWithResource(context, R.drawable.ic_notification)
            return Notification.Action.Builder(icon, label, pending)
                .apply { if (unlock && Build.VERSION.SDK_INT >= 31) setAuthenticationRequired(true) }
                .build()
        }

        private fun open(context: Context): PendingIntent = PendingIntent.getActivity(
            context, 0,
            context.packageManager.getLaunchIntentForPackage(context.packageName)!!,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun manager(context: Context) =
            context.getSystemService(NotificationManager::class.java)

        private fun channel(context: Context, id: String): String {
            val channel = if (id == RUNNING_CHANNEL) {
                NotificationChannel(id, "Transfers in progress", NotificationManager.IMPORTANCE_LOW)
            } else {
                NotificationChannel(id, "Incoming and finished files", NotificationManager.IMPORTANCE_HIGH)
                    .apply {
                        // Phyle plays its own sounds, which its settings can turn off.
                        setSound(null, null)
                        enableVibration(true)
                    }
            }
            channel.setShowBadge(id == ALERT_CHANNEL)
            manager(context).createNotificationChannel(channel)
            return id
        }
    }
}
