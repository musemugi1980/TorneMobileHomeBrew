package com.markun.tmhb

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.sin

/**
 * Diagnostics / health platform side (adopted from
 * nullpon19's fork, mod.16): the antenna beep tone,
 * health notifications, and the background periodic
 * reachability check.
 *
 * The background runner is deliberately small: an
 * inexact repeating alarm (the OS may batch it, which
 * is fine at a 5-minute-plus cadence and keeps the
 * resident load near zero), one HTTP request per run,
 * and a notification only on a state transition after
 * two consecutive failures, with a 30-minute cooldown
 * per kind — mirroring decideNasneHealth on the Dart
 * side. Config and state live in their own
 * SharedPreferences file, separate from app settings.
 */
object DiagnosticsHealth {
    private const val PREFS = "nasne_health_monitor"
    private const val ACTION_CHECK = "com.markun.tmhb.HEALTH_CHECK"
    private const val FAILURE_THRESHOLD = 2
    private const val COOLDOWN_MS = 30L * 60L * 1000L

    // Notification ids for the two health notices. The
    // launcher badge counts whatever notifications are
    // still posted, so these are also the ids
    // cancelNotifications clears when the app is opened
    // (plan 214).
    const val NOTIFICATION_ID_ABNORMAL = 4201
    const val NOTIFICATION_ID_RECOVERY = 4202

    // ---- beep -------------------------------------------------

    @Volatile
    private var beepTrack: AudioTrack? = null

    @Volatile
    private var beepFrequencyHz: Double = 0.0

    @Volatile
    private var beepRunning = false

    /** Starts or retunes the continuous sine beep. */
    @Synchronized
    fun beepStart(frequencyHz: Double): Boolean {
        if (frequencyHz <= 0.0) return false
        beepFrequencyHz = frequencyHz
        if (beepRunning) return true
        val sampleRate = 44100
        val minBuffer = AudioTrack.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuffer <= 0) return false
        val track = try {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build()
                )
                .setBufferSizeInBytes(minBuffer * 2)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
        } catch (e: Exception) {
            return false
        }
        beepTrack = track
        beepRunning = true
        thread(name = "antenna-beep", isDaemon = true) {
            val buffer = ShortArray(1024)
            var phase = 0.0
            try {
                track.play()
                while (beepRunning) {
                    val frequency = beepFrequencyHz
                    val step = 2.0 * PI * frequency / sampleRate
                    for (i in buffer.indices) {
                        // Modest amplitude: an aiming aid,
                        // not an alarm.
                        buffer[i] = (sin(phase) * 6000).toInt().toShort()
                        phase += step
                        if (phase > 2.0 * PI) phase -= 2.0 * PI
                    }
                    if (track.write(buffer, 0, buffer.size) < 0) break
                }
            } catch (e: Exception) {
                // The tone simply stops; the Dart side
                // keeps the toggle state and the next
                // sample retunes (or the viewer stops it).
            } finally {
                try {
                    track.stop()
                } catch (e: Exception) {
                    // Already stopped/released.
                }
                track.release()
                synchronized(this) {
                    if (beepTrack === track) {
                        beepTrack = null
                        beepRunning = false
                    }
                }
            }
        }
        return true
    }

    @Synchronized
    fun beepStop() {
        beepRunning = false
        beepFrequencyHz = 0.0
        try {
            beepTrack?.stop()
        } catch (e: Exception) {
            // The writer thread releases it either way.
        }
    }

    // ---- config / schedule ------------------------------------

    fun syncConfig(
        context: Context,
        enabled: Boolean,
        intervalMinutes: Int,
        sound: String,
        host: String,
        friendlyName: String,
    ) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val previousHost = prefs.getString("host", "") ?: ""
        val editor = prefs.edit()
            .putBoolean("enabled", enabled)
            .putInt("intervalMinutes", intervalMinutes.coerceAtLeast(5))
            .putString("sound", sound)
            .putString("host", host)
            .putString("friendlyName", friendlyName)
        if (previousHost != host) {
            // A different unit starts from unknown, with
            // no failure streak carried over.
            editor.putString("state", "unknown")
                .putInt("failures", 0)
                .remove("lastCheckedAtMs")
        }
        editor.apply()
        if (enabled && host.isNotEmpty()) {
            schedule(context)
        } else {
            cancelSchedule(context)
            if (!enabled) {
                // Monitoring off: a leftover notice (and
                // the launcher badge counting it) must
                // not outlive the setting that produced
                // it.
                cancelNotifications(context)
            }
        }
    }

    private fun pendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, NasneHealthReceiver::class.java)
            .setAction(ACTION_CHECK)
        return PendingIntent.getBroadcast(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun schedule(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean("enabled", false)) return
        val intervalMs =
            prefs.getInt("intervalMinutes", 15).coerceAtLeast(5) * 60_000L
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        // Inexact on purpose: no exact-alarm permission,
        // and the OS may batch wakeups. The first check
        // runs promptly so enabling gives quick feedback.
        alarm.setInexactRepeating(
            AlarmManager.ELAPSED_REALTIME_WAKEUP,
            SystemClock.elapsedRealtime() + 10_000L,
            intervalMs,
            pendingIntent(context),
        )
    }

    private fun cancelSchedule(context: Context) {
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarm.cancel(pendingIntent(context))
    }

    fun state(context: Context): Map<String, Any> {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return mapOf(
            "state" to (prefs.getString("state", "unknown") ?: "unknown"),
            "lastCheckedAtMs" to prefs.getLong("lastCheckedAtMs", 0L),
        )
    }

    // ---- check + notify ---------------------------------------

    fun runCheck(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean("enabled", false)) return
        val host = prefs.getString("host", "") ?: ""
        if (host.isEmpty()) return
        val friendlyName = prefs.getString("friendlyName", "") ?: ""
        val sound = prefs.getString("sound", "standard") ?: "standard"
        thread(name = "nasne-health-check", isDaemon = true) {
            val reachable = probe(host)
            val now = System.currentTimeMillis()
            val previous = prefs.getString("state", "unknown") ?: "unknown"
            var failures = prefs.getInt("failures", 0)
            var state = previous
            var notifyAbnormal = false
            var notifyRecovery = false
            if (reachable) {
                failures = 0
                state = "online"
                if (previous == "offline" &&
                    now - prefs.getLong("lastRecoveryNotifiedAtMs", 0L) >= COOLDOWN_MS
                ) {
                    notifyRecovery = true
                }
            } else {
                failures += 1
                if (failures >= FAILURE_THRESHOLD) {
                    state = "offline"
                    if (previous != "offline" &&
                        now - prefs.getLong("lastAbnormalNotifiedAtMs", 0L) >= COOLDOWN_MS
                    ) {
                        notifyAbnormal = true
                    }
                }
            }
            val editor = prefs.edit()
                .putString("state", state)
                .putInt("failures", failures)
                .putLong("lastCheckedAtMs", now)
            if (notifyAbnormal) editor.putLong("lastAbnormalNotifiedAtMs", now)
            if (notifyRecovery) editor.putLong("lastRecoveryNotifiedAtMs", now)
            editor.apply()
            if (notifyAbnormal) {
                // Never leave both notices up: the stale
                // recovery notice goes before the
                // abnormal one is posted.
                cancelNotification(context, NOTIFICATION_ID_RECOVERY)
                showNotification(
                    context,
                    title = "nasne に接続できません",
                    body = "$friendlyName が応答しません。電源やネットワークをご確認ください。",
                    abnormal = true,
                    sound = sound,
                )
            } else if (notifyRecovery) {
                cancelNotification(context, NOTIFICATION_ID_ABNORMAL)
                showNotification(
                    context,
                    title = "nasne が復旧しました",
                    body = "$friendlyName への接続が回復しました。",
                    abnormal = false,
                    sound = sound,
                )
            } else if (reachable) {
                // Reachable again (or still online) with
                // no recovery notice — e.g. inside the
                // cooldown. The abnormal notice is stale
                // either way and must not keep the badge.
                cancelNotification(context, NOTIFICATION_ID_ABNORMAL)
            } else if (state == "offline") {
                // Offline with the abnormal notice
                // suppressed by the cooldown: the
                // recovery notice is the stale one.
                cancelNotification(context, NOTIFICATION_ID_RECOVERY)
            }
        }
    }

    private fun probe(host: String): Boolean {
        var connection: HttpURLConnection? = null
        return try {
            val url = URL("http://$host:64210/status/currDateGet")
            connection = url.openConnection() as HttpURLConnection
            connection.connectTimeout = 5000
            connection.readTimeout = 5000
            connection.requestMethod = "GET"
            connection.responseCode == 200
        } catch (e: Exception) {
            false
        } finally {
            connection?.disconnect()
        }
    }

    /**
     * Clears both health notifications. Opening the app
     * is the acknowledgement: setAutoCancel only fires
     * on a notification tap, so without this the notices
     * (and the launcher badge counting them) stayed up
     * after the viewer had already opened the app by
     * hand (plan 214).
     */
    fun cancelNotifications(context: Context) {
        cancelNotification(context, NOTIFICATION_ID_ABNORMAL)
        cancelNotification(context, NOTIFICATION_ID_RECOVERY)
    }

    private fun cancelNotification(context: Context, id: Int) {
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(id)
    }

    fun showNotification(
        context: Context,
        title: String,
        body: String,
        abnormal: Boolean,
        sound: String,
    ) {
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        // Channel sound is immutable once created, so the
        // sound choice is part of the channel id; changing
        // the setting simply uses the other channel. The
        // viewer can still override per channel in the OS
        // notification settings.
        val channelId = "nasne_health_${if (abnormal) "alert" else "recovery"}_$sound"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                if (abnormal) "nasne 異常" else "nasne 復旧",
                if (abnormal) {
                    NotificationManager.IMPORTANCE_DEFAULT
                } else {
                    NotificationManager.IMPORTANCE_LOW
                },
            )
            val soundUri: Uri? = when (sound) {
                "silent" -> null
                "alarm" -> RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                else -> RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            }
            channel.setSound(
                soundUri,
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            manager.createNotificationChannel(channel)
        }
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
        val contentIntent = launch?.let {
            PendingIntent.getActivity(
                context,
                if (abnormal) 1 else 2,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O && sound == "silent") {
            builder.setSilent(true)
        }
        // The two notices are opposite states of one
        // monitor; posting one always clears the other,
        // whichever caller posts it.
        cancelNotification(
            context,
            if (abnormal) NOTIFICATION_ID_RECOVERY else NOTIFICATION_ID_ABNORMAL,
        )
        try {
            manager.notify(
                if (abnormal) NOTIFICATION_ID_ABNORMAL else NOTIFICATION_ID_RECOVERY,
                builder.build(),
            )
        } catch (e: SecurityException) {
            // Notification permission not granted; the
            // status line in settings still shows it.
        }
    }
}

class NasneHealthReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        DiagnosticsHealth.runCheck(context)
    }
}

class NasneHealthBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            DiagnosticsHealth.schedule(context)
        }
    }
}
