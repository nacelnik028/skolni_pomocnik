package cz.vit.skolni_planovac

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

/** Výsledek instalace: dotaz na uživatele, nebo důvod neúspěchu. */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        when (status) {
            PackageInstaller.STATUS_SUCCESS -> return
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val ask = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (ask != null) context.startActivity(ask.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            else -> MainActivity.channel?.invokeMethod(
                "installFailed",
                when (status) {
                    PackageInstaller.STATUS_FAILURE_ABORTED -> "Instalace byla zrušena."
                    PackageInstaller.STATUS_FAILURE_CONFLICT ->
                        "Nová verze má jiný podpis než tahle. Je potřeba ji jednou nainstalovat ručně."
                    PackageInstaller.STATUS_FAILURE_STORAGE -> "V telefonu není dost místa."
                    PackageInstaller.STATUS_FAILURE_BLOCKED -> "Instalaci zablokoval telefon."
                    else -> "Aktualizaci se nepodařilo nainstalovat."
                },
            )
        }
    }
}
