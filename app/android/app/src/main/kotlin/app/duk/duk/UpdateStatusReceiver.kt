package app.duk.duk

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

/**
 * Hears how an update install went (MainActivity.installApk). If Android wants the
 * learner to confirm: an update started from a button shows the confirmation; a silent
 * one (the app was in the background) is dropped and remembered, so the next update is
 * offered with a button instead of failing silently again.
 */
class UpdateStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status != PackageInstaller.STATUS_PENDING_USER_ACTION) return
        if (intent.getBooleanExtra(EXTRA_SILENT, false)) {
            prefs(context).edit().putLong(KEY_FAILED_ON, versionCode(context)).apply()
            return
        }
        val confirm = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
        } ?: return
        context.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    companion object {
        const val EXTRA_SILENT = "app.duk.duk.SILENT"
        private const val KEY_FAILED_ON = "silent_failed_on"

        private fun prefs(context: Context) =
            context.getSharedPreferences("ducklearn_update", Context.MODE_PRIVATE)

        private fun versionCode(context: Context): Long {
            val info = context.packageManager.getPackageInfo(context.packageName, 0)
            @Suppress("DEPRECATION")
            return if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
        }

        /** A silent update already needed a confirmation on the version installed now. */
        fun silentFailedOnThisVersion(context: Context): Boolean =
            prefs(context).getLong(KEY_FAILED_ON, -1) == versionCode(context)
    }
}
