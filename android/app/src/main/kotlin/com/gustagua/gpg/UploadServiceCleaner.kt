package com.gustagua.gpg

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.util.Log
import com.dexterous.flutterlocalnotifications.ForegroundService

/**
 * Detiene el servicio en primer plano del envío de reportes y quita su
 * notificación, sin pasar por Dart.
 *
 * El servicio solo mantiene vivo el proceso mientras el motor de Flutter sigue
 * subiendo. Si el motor se destruye (el piletero toca Atrás en la pantalla
 * principal, el sistema destruye la pantalla), Dart ya no está para detenerlo y
 * la notificación diría «Enviando» sin enviar nada. Por eso esto es nativo.
 */
object UploadServiceCleaner {
    /** Mismo valor que `PluginUploadServiceGateway.notificationId` en Dart. */
    const val NOTIFICATION_ID = 7001

    private const val TAG = "UploadServiceCleaner"

    fun stop(context: Context) {
        try {
            context.stopService(Intent(context, ForegroundService::class.java))
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.cancel(NOTIFICATION_ID)
        } catch (e: Exception) {
            // Nunca debe tumbar la app: en el peor caso la notificación queda
            // hasta que el sistema mata el proceso (stopWithTask).
            Log.w(TAG, "No se pudo detener el servicio de envío", e)
        }
    }
}
