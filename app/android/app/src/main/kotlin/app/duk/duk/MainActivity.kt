package app.duk.duk

import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Receives text from other apps: "Share" (ACTION_SEND) and the text-selection menu
 * (ACTION_PROCESS_TEXT). The text is handed to Dart over the "ducklearn/share" channel:
 * Dart asks for text that launched the app, and is told about text arriving later.
 */
class MainActivity : FlutterActivity() {
    private var pending: String? = null
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pending = sharedText(intent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ducklearn/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "installApk" -> {
                    val problem = installApk(
                        call.argument<String>("path")!!,
                        call.argument<Boolean>("silent") ?: false,
                    )
                    if (problem == null) result.success(null) else result.error(problem, null, null)
                }
                "canUpdateSilently" -> result.success(canUpdateSilently())
                else -> result.notImplemented()
            }
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ducklearn/share").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "takeSharedText") {
                    result.success(pending)
                    pending = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    /**
     * Installs a downloaded update with Android's own installer (a PackageInstaller
     * session; see lib/platform/updater.dart). From Android 12 an app may update itself
     * with no prompt when it asks for USER_ACTION_NOT_REQUIRED and holds
     * UPDATE_PACKAGES_WITHOUT_USER_ACTION. If Android still wants a confirmation,
     * [UpdateStatusReceiver] shows it (or, for a [silent] install, records that silent
     * updates don't work here so the next one is offered with a button instead).
     */
    private fun installApk(path: String, silent: Boolean): String? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            if (silent) return "needs_permission"
            // One-time: the learner allows DuckLearn to install its own updates.
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            return "needs_permission"
        }
        // only an APK the updater downloaded into its own cache folder
        val file = File(path).canonicalFile
        val updates = File(cacheDir, "ducklearn_updates").canonicalFile
        if (file.parentFile != updates || !file.name.endsWith(".apk")) return "bad_path"
        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(packageName)
            setSize(file.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            if (Build.VERSION.SDK_INT >= 34) setRequestUpdateOwnership(true)
        }
        return try {
            val id = installer.createSession(params)
            installer.openSession(id).use { session ->
                file.inputStream().use { input ->
                    session.openWrite("base.apk", 0, file.length()).use { out ->
                        input.copyTo(out)
                        session.fsync(out)
                    }
                }
                val status = Intent(this, UpdateStatusReceiver::class.java)
                    .putExtra(UpdateStatusReceiver.EXTRA_SILENT, silent)
                var flags = PendingIntent.FLAG_UPDATE_CURRENT
                // the installer adds the result to the intent, so it must be mutable
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
                session.commit(PendingIntent.getBroadcast(this, id, status, flags).intentSender)
            }
            null
        } catch (e: Exception) {
            "install_failed"
        }
    }

    /** True when an update can probably go in with no prompt (Android 12+, allowed to
     *  install, and silent updates haven't already failed on this version). */
    private fun canUpdateSilently(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        if (!packageManager.canRequestPackageInstalls()) return false
        return !UpdateStatusReceiver.silentFailedOnThisVersion(this)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val text = sharedText(intent) ?: return
        channel?.invokeMethod("sharedText", text) ?: run { pending = text }
    }

    private fun sharedText(intent: Intent?): String? = when (intent?.action) {
        Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT)
        Intent.ACTION_PROCESS_TEXT -> intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
        else -> null
    }?.takeIf { it.isNotBlank() }
        // any app can share in: cap the size so a huge text can't freeze the reader
        ?.take(20000)
}
