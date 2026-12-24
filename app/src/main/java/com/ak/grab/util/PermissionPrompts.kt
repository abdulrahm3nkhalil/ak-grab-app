package com.ak.grab.util

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.preference.PreferenceManager
import com.ak.grab.R
import com.google.android.material.dialog.MaterialAlertDialogBuilder

/**
 * Permissions are asked for at the moment they are needed, never up front on a welcome screen.
 * Each one has a single-line reason before the system dialog, and refusing any of them leaves the
 * app working. A refusal is remembered: the same ask is not repeated unless the user changes the
 * setting that needs it, which clears the memory through [reset].
 */
object PermissionPrompts {

    private const val NOTIFICATIONS = "asked_notifications"
    private const val BATTERY = "asked_battery_exemption"
    private const val ALARMS = "asked_exact_alarms"

    fun pendingNotifications() = "pending_notification_ask"
    fun pendingBattery() = "pending_battery_ask"
    fun pendingAlarms() = "pending_alarm_ask"

    /** Called on the first screen that becomes visible after an ask was queued. */
    fun flush(activity: Activity) {
        val prefs = PreferenceManager.getDefaultSharedPreferences(activity)
        if (prefs.getBoolean(pendingNotifications(), false)) {
            prefs.edit().putBoolean(pendingNotifications(), false).apply()
            askNotifications(activity)
        }
        if (prefs.getBoolean(pendingBattery(), false)) {
            prefs.edit().putBoolean(pendingBattery(), false).apply()
            askBattery(activity)
        }
        if (prefs.getBoolean(pendingAlarms(), false)) {
            prefs.edit().putBoolean(pendingAlarms(), false).apply()
            askExactAlarms(activity)
        }
    }

    fun askNotifications(activity: Activity) {
        if (Build.VERSION.SDK_INT < 33) return
        if (ContextCompat.checkSelfPermission(activity, Manifest.permission.POST_NOTIFICATIONS)
            == PackageManager.PERMISSION_GRANTED
        ) return
        val prefs = PreferenceManager.getDefaultSharedPreferences(activity)
        if (prefs.getBoolean(NOTIFICATIONS, false)) return

        MaterialAlertDialogBuilder(activity)
            .setMessage(R.string.permission_notifications_reason)
            .setPositiveButton(R.string.permission_allow) { _, _ ->
                prefs.edit().putBoolean(NOTIFICATIONS, true).apply()
                ActivityCompat.requestPermissions(
                    activity, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7801
                )
            }
            .setNegativeButton(R.string.permission_not_now, null)
            .show()
    }

    fun askBattery(activity: Activity) {
        val power = activity.getSystemService(Activity.POWER_SERVICE) as PowerManager
        if (power.isIgnoringBatteryOptimizations(activity.packageName)) return
        val prefs = PreferenceManager.getDefaultSharedPreferences(activity)
        if (prefs.getBoolean(BATTERY, false)) return

        MaterialAlertDialogBuilder(activity)
            .setMessage(R.string.permission_battery_reason)
            .setPositiveButton(R.string.permission_allow) { _, _ ->
                prefs.edit().putBoolean(BATTERY, true).apply()
                runCatching {
                    activity.startActivity(
                        Intent(
                            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                            Uri.parse("package:${activity.packageName}")
                        )
                    )
                }
            }
            .setNegativeButton(R.string.permission_not_now, null)
            .show()
    }

    fun askExactAlarms(activity: Activity) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val alarms = activity.getSystemService(Activity.ALARM_SERVICE) as android.app.AlarmManager
        if (alarms.canScheduleExactAlarms()) return
        val prefs = PreferenceManager.getDefaultSharedPreferences(activity)
        if (prefs.getBoolean(ALARMS, false)) return

        MaterialAlertDialogBuilder(activity)
            .setMessage(R.string.permission_alarms_reason)
            .setPositiveButton(R.string.permission_allow) { _, _ ->
                prefs.edit().putBoolean(ALARMS, true).apply()
                runCatching {
                    activity.startActivity(
                        Intent(
                            Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                            Uri.parse("package:${activity.packageName}")
                        )
                    )
                }
            }
            .setNegativeButton(R.string.permission_not_now, null)
            .show()
    }

    /** The user changed a setting that needs the permission again, so it may be asked once more. */
    fun reset(activity: Activity, which: String) {
        PreferenceManager.getDefaultSharedPreferences(activity).edit()
            .putBoolean(which, false).apply()
    }
}
