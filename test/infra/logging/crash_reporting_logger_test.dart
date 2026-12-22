import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/crash_reporting/crash_reporter.dart';
import 'package:gpg/infra/logging/crash_reporting_logger.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;

class _RecordingLogger implements LoggerPort {
  final calls = <String>[];

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) =>
      calls.add('debug:$message');

  @override
  void info(String message, {Map<String, dynamic>? ctx}) =>
      calls.add('info:$message');

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      calls.add('warn:$message');

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => calls.add('error:$message');
}

class _FakeReporter implements CrashReporter {
  _FakeReporter({this.enabled = true, this.throws = false});

  final bool enabled;
  final bool throws;
  final captured = <({String message, Object? exception, Map? ctx})>[];

  @override
  bool get isEnabled => enabled;

  @override
  void captureError(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {
    if (throws) throw StateError('el reporter falló');
    captured.add((message: message, exception: exception, ctx: ctx));
  }

  @override
  void captureMeasurement(String name, {Map<String, dynamic>? ctx}) {}

  @override
  void identifyUser(String userId) {}

  @override
  void clearUser() {}
}

void main() {
  test(
    'error se delega al logger y se reporta con su excepción y contexto',
    () {
      final inner = _RecordingLogger();
      final reporter = _FakeReporter();
      final logger = CrashReportingLogger(inner: inner, reporter: reporter);
      final boom = StateError('boom');

      logger.error('Falló el envío', exception: boom, ctx: {'report_id': 'r1'});

      expect(inner.calls, ['error:Falló el envío']);
      expect(reporter.captured, hasLength(1));
      expect(reporter.captured.single.message, 'Falló el envío');
      expect(reporter.captured.single.exception, same(boom));
      expect(reporter.captured.single.ctx, {'report_id': 'r1'});
    },
  );

  test('un error sin excepción también se reporta (solo el mensaje)', () {
    final reporter = _FakeReporter();
    CrashReportingLogger(
      inner: _RecordingLogger(),
      reporter: reporter,
    ).error('Cola inconsistente');
    expect(reporter.captured.single.exception, isNull);
  });

  test('debug, info y warn se delegan y no se reportan', () {
    final inner = _RecordingLogger();
    final reporter = _FakeReporter();
    CrashReportingLogger(inner: inner, reporter: reporter)
      ..debug('d')
      ..info('i')
      ..warn('w');
    expect(inner.calls, ['debug:d', 'info:i', 'warn:w']);
    expect(reporter.captured, isEmpty);
  });

  test('con el reporte apagado solo loguea', () {
    final inner = _RecordingLogger();
    final reporter = _FakeReporter(enabled: false);
    CrashReportingLogger(inner: inner, reporter: reporter).error('x');
    expect(inner.calls, ['error:x']);
    expect(reporter.captured, isEmpty);
  });

  test('si el reporter falla, el error no se propaga', () {
    final inner = _RecordingLogger();
    final logger = CrashReportingLogger(
      inner: inner,
      reporter: _FakeReporter(throws: true),
    );
    expect(
      () => logger.error('x', exception: StateError('y')),
      returnsNormally,
    );
    expect(inner.calls, ['error:x']);
  });

  test('NoopCrashReporter no está activo y no falla', () {
    const reporter = NoopCrashReporter();
    expect(reporter.isEnabled, isFalse);
    reporter
      ..captureError('x')
      ..identifyUser('u')
      ..clearUser();
  });
}
