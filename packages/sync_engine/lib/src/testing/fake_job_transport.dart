import 'dart:async';

import '../model/job.dart';
import '../model/job_result.dart';
import '../ports/job_transport.dart';

/// [JobTransport] de tests, con perillas: se le dice qué contestar a cada
/// trabajo (red caída, rechazo, 401, 429, respuesta perdida), se puede dejar
/// una llamada colgada y se anota cada envío.
final class FakeJobTransport implements JobTransport {
  /// Lo que contesta cuando nadie le dijo otra cosa.
  JobResult defaultResult = const JobDone();

  /// Cada trabajo que se envió, en orden (con repeticiones).
  final List<SyncJob> sent = [];

  final Map<String, List<JobResult>> _scripted = {};
  final Map<String, Completer<void>> _holds = {};
  final Map<String, List<(int, int)>> _progressSteps = {};
  JobResult Function(SyncJob job)? _handler;

  /// Las próximas respuestas para [jobId], una por envío. Cuando se acaban,
  /// vuelve a [defaultResult].
  void script(String jobId, List<JobResult> results) =>
      _scripted[jobId] = [...results];

  /// Responde con [handler] a todo lo que no tenga respuesta propia.
  void respondWith(JobResult Function(SyncJob job) handler) =>
      _handler = handler;

  /// El próximo envío de [jobId] avisa estos avances antes de contestar.
  void progressFor(String jobId, List<(int sent, int total)> steps) =>
      _progressSteps[jobId] = steps;

  /// El próximo envío de [jobId] queda colgado hasta [release].
  void hold(String jobId) => _holds[jobId] = Completer<void>();

  /// Suelta un envío colgado con [hold].
  void release(String jobId) => _holds.remove(jobId)?.complete();

  /// Cuántas veces se envió [jobId].
  int sendsOf(String jobId) => sent.where((j) => j.id == jobId).length;

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    sent.add(job);
    final steps = _progressSteps.remove(job.id);
    if (steps != null && onProgress != null) {
      for (final (done, total) in steps) {
        onProgress(done, total);
      }
    }
    final hold = _holds[job.id];
    if (hold != null) await hold.future;
    final queue = _scripted[job.id];
    if (queue != null && queue.isNotEmpty) return queue.removeAt(0);
    return _handler?.call(job) ?? defaultResult;
  }
}
