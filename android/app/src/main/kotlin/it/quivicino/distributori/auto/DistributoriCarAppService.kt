package it.quivicino.distributori.auto

import android.content.Intent
import android.content.pm.ApplicationInfo
import androidx.car.app.CarAppService
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.validation.HostValidator

/** Si attiva quando il telefono si collega ad Android Auto. Parte sempre dalla schermata «Cosa cerchi?». */
class DistributoriCarAppService : CarAppService() {

    override fun onCreate() {
        super.onCreate()
        Diagnosi.installa(this)
        it.quivicino.distributori.CopiaDisco.inizializza(this)
    }

    override fun createHostValidator(): HostValidator =
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            // Versione di prova: accetta anche l'emulatore di Android Auto sul PC (Desktop Head Unit)
            HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        } else {
            HostValidator.Builder(applicationContext)
                .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
                .build()
        }

    override fun onCreateSession(): Session = object : Session() {
        override fun onCreateScreen(intent: Intent): Screen = SchermataScelta(carContext)
    }
}
