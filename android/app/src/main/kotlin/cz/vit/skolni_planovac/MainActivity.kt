package cz.vit.skolni_planovac

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/** Aktualizace aplikace přes systémový PackageInstaller (viz lib/app/updater.dart). */
class MainActivity : FlutterActivity() {
    companion object {
        /** Kanál živé aktivity, přes který [UpdateReceiver] hlásí neúspěch. */
        var channel: MethodChannel? = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cz.vit.skolni_planovac/update")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "isMetered" -> {
                    val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                    result.success(cm.isActiveNetworkMetered)
                }
                "canInstallSilently" -> result.success(canInstallSilently())
                "install" -> {
                    val file = File(call.arguments as String)
                    val main = Handler(Looper.getMainLooper())
                    thread {
                        try {
                            install(file)
                            main.post { result.success(null) }
                        } catch (e: Exception) {
                            main.post { result.error("install", e.message, null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** Bez dotazu jde aktualizovat od Androidu 12 a jen když se aplikace minule nainstalovala sama. */
    private fun canInstallSilently(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        return packageManager.canRequestPackageInstalls() &&
            packageManager.getInstallSourceInfo(packageName).installingPackageName == packageName
    }

    private fun install(apk: File) {
        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(packageName)
        params.setSize(apk.length())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        installer.openSession(id).use { session ->
            try {
                session.openWrite("aktualizace.apk", 0, apk.length()).use { out ->
                    apk.inputStream().use { it.copyTo(out) }
                    session.fsync(out)
                }
                var flags = PendingIntent.FLAG_UPDATE_CURRENT
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
                val intent = Intent(this, UpdateReceiver::class.java)
                session.commit(PendingIntent.getBroadcast(this, id, intent, flags).intentSender)
            } catch (e: Exception) {
                session.abandon()
                throw e
            }
        }
    }
}
