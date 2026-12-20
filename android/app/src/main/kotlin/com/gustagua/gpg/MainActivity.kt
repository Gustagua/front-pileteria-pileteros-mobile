package com.gustagua.gpg

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Al arrancar no queda ningún servicio de una corrida anterior.
        UploadServiceCleaner.stop(this)
        super.onCreate(savedInstanceState)
    }

    override fun onDestroy() {
        // La pantalla (y con ella el motor de Flutter) se destruye: la cola deja
        // de correr, así que el servicio no tiene nada que mantener vivo. Un
        // cambio de configuración recrea la pantalla y no cuenta.
        if (!isChangingConfigurations) {
            UploadServiceCleaner.stop(this)
        }
        super.onDestroy()
    }
}
