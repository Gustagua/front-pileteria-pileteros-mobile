import '../model/job.dart';
import '../model/job_result.dart';

/// Avance de una transferencia: bytes enviados y total.
typedef TransferProgress = void Function(int sentBytes, int totalBytes);

/// Envía un trabajo al servidor y devuelve su resultado **ya clasificado**
/// ([JobResult]). El motor no conoce Supabase ni R2: habla solo con esta
/// interfaz.
///
/// Las implementaciones deciden por [SyncJob.type] o [SyncJob.lane] cómo
/// enviarlo: un comando a una RPC de Supabase, o un archivo con la dirección
/// firmada que Supabase devuelve. Pueden ser dos clases, una por carril.
///
/// Reglas:
/// - Clasifica por código (HTTP, código de la RPC), nunca por texto.
/// - No lanza por una falla esperada: la devuelve como [JobRetry],
///   [JobInvalid], [JobNeedsSession] o [JobThrottled].
/// - Es idempotente: enviar dos veces el mismo trabajo da el mismo resultado
///   (el servidor responde «ya estaba» con [JobDone.alreadyExisted]).
abstract interface class JobTransport {
  /// [onProgress] es opcional y solo lo usan los envíos de archivos.
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress});
}
