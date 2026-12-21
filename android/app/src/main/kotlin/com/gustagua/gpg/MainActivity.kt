package com.gustagua.gpg

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Atrás en la pantalla principal con subidas en curso: la app queda en
        // segundo plano en vez de cerrarse, y el servicio mantiene viva la subida.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "moveToBackground" -> result.success(moveTaskToBack(true))
                    else -> result.notImplemented()
                }
            }
    }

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

    companion object {
        /** Mismo valor que `PluginAppBackGateway.channel` en Dart. */
        const val CHANNEL = "com.gustagua.gpg/app_back"
    }
}
