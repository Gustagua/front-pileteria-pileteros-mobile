// test/qa/salida_con_borradores_qa_support.dart
//
// Apoyo de los tests de QA de mobile#90 (salida con borradores y ajuste «Subir
// en segundo plano»): arma cada pantalla con el tema real de la app, el tamaño
// y el texto que se pidan. Solo lo usa test/qa.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/infra/cache/visita_state_cache.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/foreground/background_upload_preference.dart';
import 'package:gpg/infra/sync/sync_requester.dart';
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/viewmodels/visita_viewmodel.dart';
import 'package:gpg/presentation/features/pools/views/check_out_bottom_sheet.dart';
import 'package:gpg/presentation/features/pools/views/pools_list_view.dart';
import 'package:gpg/presentation/features/settings/widgets/background_upload_tile.dart';
import 'package:gpg/presentation/widgets/background_upload_notice_dialog.dart';
import 'package:gustagua_core/gustagua_core.dart'
    hide ConsoleLogger, LoggerPort, NullLogger;
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../presentation/features/pools/pools_test_support.dart';

/// Los dos temas reales de la app.
final Map<String, ThemeData> qaThemes = {
  'claro': GustaguaTheme.light,
  'oscuro': GustaguaTheme.dark,
};

/// Marca la raíz de la app, para sacar capturas de pantalla (revisión visual).
const Key qaCaptureKey = Key('qa-captura');

Widget qaApp({
  required ThemeData theme,
  required Widget home,
  double textScale = 1,
}) => RepaintBoundary(
  key: qaCaptureKey,
  child: MaterialApp(
    theme: theme,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  ),
);

void qaSetSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Un `VisitaViewModel` con la visita de `c1` abierta [entradaHace] atrás
/// (negativo = entrada en el futuro, para provocar «anterior a la entrada»).
VisitaViewModel qaVisita(
  FakeVisitaRepository repository, {
  Duration entradaHace = const Duration(hours: 1),
}) {
  final cache = MockVisitaStateCache();
  final visita = VisitaActiva(
    visitaId: 'v1',
    cuentaId: 'c1',
    cuentaNombre: 'Hotel Sol',
    pileteroId: 'p1',
    entradaTimestamp: DateTime.now().subtract(entradaHace),
  );
  when(() => cache.hasVisitaActiva).thenReturn(true);
  when(() => cache.visitaActiva).thenReturn(visita);
  when(() => cache.cuentaActivaId).thenReturn('c1');
  when(() => cache.cuentaActivaNombre).thenReturn('Hotel Sol');
  when(() => cache.visitaActivaId).thenReturn('v1');
  return VisitaViewModel(
    visitaRepository: repository,
    visitaStateCache: cache,
    syncRequester: SyncRequester(logger: const NullLogger()),
    logger: const NullLogger(),
    getPileteroId: () => 'p1',
    cuentaId: 'c1',
    cuentaNombre: 'Hotel Sol',
  );
}

/// El aviso de salida abierto sobre una pantalla vacía.
class SheetRig {
  SheetRig({Duration entradaHace = const Duration(hours: 1)}) {
    visita = qaVisita(repository, entradaHace: entradaHace);
  }

  final FakeVisitaRepository repository = FakeVisitaRepository();
  late final VisitaViewModel visita;
  CheckOutResult? result;

  void dispose() => visita.dispose();

  Future<void> open(
    WidgetTester tester, {
    required ThemeData theme,
    Size size = const Size(360, 800),
    double textScale = 1,
    int drafts = 2,
    int pending = 1,
    int completed = 1,
  }) async {
    qaSetSize(tester, size);
    await tester.pumpWidget(
      ChangeNotifierProvider<VisitaViewModel>.value(
        value: visita,
        child: qaApp(
          theme: theme,
          textScale: textScale,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await CheckOutBottomSheet.show(
                      context,
                      cuentaNombre: 'Hotel Sol',
                      pendingPools: pending,
                      draftsCount: drafts,
                      completedCount: completed,
                      totalPools: completed + drafts + pending,
                    );
                  },
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }
}

class _MockCatalog extends Mock implements CatalogRepository {}

class _MockDrafts extends Mock implements ReportDraftService {}

/// La lista de piscinas con la salida lista para probar.
class PoolsRig {
  PoolsRig({required this.states}) {
    visita = qaVisita(FakeVisitaRepository());
    when(() => catalog.getPiscinas()).thenAnswer(
      (_) async => Result.success([
        for (final id in states.keys)
          Piscina(
            id: int.parse(id),
            cuentaId: 'c1',
            nombre: 'Pileta $id',
            activo: true,
            createdAt: DateTime(2026, 12, 22, 9),
            updatedAt: DateTime(2026, 12, 22, 9),
          ),
      ]),
    );
    when(() => drafts.getPoolStates(any())).thenAnswer((_) => Map.of(states));
    when(() => drafts.clearCuentaDrafts(any())).thenAnswer((_) async {});
  }

  final Map<String, ReportState> states;
  final CatalogRepository catalog = _MockCatalog();
  final ReportDraftService drafts = _MockDrafts();
  late final VisitaViewModel visita;
  final List<Piscina> opened = [];

  void dispose() => visita.dispose();

  Future<void> open(
    WidgetTester tester, {
    required ThemeData theme,
    Size size = const Size(360, 2400),
    double textScale = 1,
  }) async {
    qaSetSize(tester, size);
    final vm = PoolsListViewModel(
      catalogRepository: catalog,
      draftService: drafts,
      cuentaId: 'c1',
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      qaApp(
        theme: theme,
        textScale: textScale,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push<bool>(
                  MaterialPageRoute<bool>(
                    builder: (_) => MultiProvider(
                      providers: [
                        ChangeNotifierProvider<PoolsListViewModel>.value(
                          value: vm,
                        ),
                        ChangeNotifierProvider<VisitaViewModel>.value(
                          value: visita,
                        ),
                      ],
                      child: PoolsListView(
                        cuentaNombre: 'Hotel Sol',
                        onPiscinaSelected: opened.add,
                      ),
                    ),
                  ),
                ),
                child: const Text('entrar'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('entrar'));
    await tester.pumpAndSettle();
  }
}

Future<void> qaTapText(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Una preferencia en memoria para el ajuste y el aviso.
class QaPreference implements BackgroundUploadPreference {
  QaPreference({this.enabled = true, this.pending});

  bool enabled;
  BackgroundUploadFailure? pending;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<void> setEnabled(bool value) async {
    enabled = value;
    if (value) pending = null;
  }

  @override
  Future<void> disableAfterFailure(BackgroundUploadFailure reason) async {
    enabled = false;
    pending = reason;
  }

  @override
  Future<BackgroundUploadFailure?> takePendingNotice() async {
    final p = pending;
    pending = null;
    return p;
  }
}

/// El ajuste «Subir en segundo plano» en una pantalla, listo para mirar.
Future<StreamController<BackgroundUploadFailure>> openTile(
  WidgetTester tester, {
  required ThemeData theme,
  required QaPreference preference,
  Size size = const Size(360, 800),
  double textScale = 1,
}) async {
  qaSetSize(tester, size);
  final fallbacks = StreamController<BackgroundUploadFailure>.broadcast();
  addTearDown(fallbacks.close);
  await tester.pumpWidget(
    qaApp(
      theme: theme,
      textScale: textScale,
      home: Scaffold(
        appBar: AppBar(title: const Text('Configuración')),
        body: SingleChildScrollView(
          child: BackgroundUploadTile(
            preference: preference,
            fallbacks: fallbacks.stream,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return fallbacks;
}

/// El aviso «Dejamos de subir en segundo plano» abierto.
Future<void> openNotice(
  WidgetTester tester, {
  required ThemeData theme,
  required BackgroundUploadFailure reason,
  Size size = const Size(360, 800),
  double textScale = 1,
}) async {
  qaSetSize(tester, size);
  await tester.pumpWidget(
    qaApp(
      theme: theme,
      textScale: textScale,
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () => showBackgroundUploadNoticeDialog(context, reason),
            child: const Text('abrir'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
}

/// Corre las guías de accesibilidad de Flutter y devuelve las que fallan
/// (con su mensaje), para ver todas juntas y no solo la primera.
Future<List<String>> failedGuidelines(
  WidgetTester tester, {
  bool contrast = true,
  bool label = true,
}) async {
  final guidelines = <String, AccessibilityGuideline>{
    'tamaño de toque Android (48 dp)': androidTapTargetGuideline,
    'tamaño de toque iOS (44 pt)': iOSTapTargetGuideline,
    if (label) 'etiqueta en todo lo tocable': labeledTapTargetGuideline,
    if (contrast) 'contraste de texto 4,5:1': textContrastGuideline,
  };
  final failures = <String>[];
  for (final entry in guidelines.entries) {
    try {
      await expectLater(tester, meetsGuideline(entry.value));
    } on TestFailure catch (e) {
      failures.add('${entry.key}: ${e.message}');
    }
  }
  return failures;
}
