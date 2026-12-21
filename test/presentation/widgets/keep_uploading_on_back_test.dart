// test/presentation/widgets/keep_uploading_on_back_test.dart
//
// Atrás en la pantalla principal (mobile#70): con subidas en curso deja la app
// en segundo plano y la subida sigue; sin subidas, Atrás cierra como siempre.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/app_back_gateway.dart';
import 'package:gpg/presentation/widgets/keep_uploading_on_back.dart';

class _FakeBack implements AppBackGateway {
  int moves = 0;
  bool result = true;

  @override
  Future<bool> moveToBackground() async {
    moves++;
    return result;
  }
}

void main() {
  late ValueNotifier<bool> uploading;
  late _FakeBack back;
  late List<MethodCall> systemCalls;

  setUp(() {
    uploading = ValueNotifier<bool>(false);
    back = _FakeBack();
    systemCalls = [];
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          systemCalls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    uploading.dispose();
  });

  Future<void> pumpHome(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: KeepUploadingOnBack(
        uploading: uploading,
        gateway: back,
        child: const Scaffold(body: Text('principal')),
      ),
    ),
  );

  Future<void> pressBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
  }

  testWidgets('con subidas en curso, Atrás deja la app en segundo plano', (
    tester,
  ) async {
    uploading.value = true;
    await pumpHome(tester);

    await pressBack(tester);

    expect(back.moves, 1);
    expect(
      systemCalls.where((c) => c.method == 'SystemNavigator.pop'),
      isEmpty,
    );
  });

  testWidgets('sin subidas, Atrás cierra como siempre', (tester) async {
    await pumpHome(tester);

    await pressBack(tester);

    expect(back.moves, 0);
    expect(
      systemCalls.where((c) => c.method == 'SystemNavigator.pop'),
      isNotEmpty,
    );
  });

  testWidgets('si no se puede mandar a segundo plano, cierra', (tester) async {
    uploading.value = true;
    back.result = false;
    await pumpHome(tester);

    await pressBack(tester);

    expect(back.moves, 1);
    expect(
      systemCalls.where((c) => c.method == 'SystemNavigator.pop'),
      isNotEmpty,
    );
  });

  testWidgets('sigue el estado: termina la subida y Atrás vuelve a cerrar', (
    tester,
  ) async {
    uploading.value = true;
    await pumpHome(tester);
    await pressBack(tester);
    expect(back.moves, 1);

    uploading.value = false;
    await tester.pump();
    await pressBack(tester);

    expect(back.moves, 1);
    expect(
      systemCalls.where((c) => c.method == 'SystemNavigator.pop'),
      isNotEmpty,
    );
  });

  testWidgets('dos Atrás seguidos con subidas no cierran la app', (
    tester,
  ) async {
    uploading.value = true;
    await pumpHome(tester);

    await pressBack(tester);
    await pressBack(tester);

    expect(back.moves, 2);
    expect(
      systemCalls.where((c) => c.method == 'SystemNavigator.pop'),
      isEmpty,
    );
  });

  testWidgets('en una pantalla de adentro Atrás vuelve normalmente', (
    tester,
  ) async {
    uploading.value = true;
    await tester.pumpWidget(
      MaterialApp(
        home: KeepUploadingOnBack(
          uploading: uploading,
          gateway: back,
          child: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(body: Text('adentro')),
                  ),
                ),
                child: const Text('ir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ir'));
    await tester.pumpAndSettle();
    expect(find.text('adentro'), findsOneWidget);

    await pressBack(tester);
    await tester.pumpAndSettle();

    expect(find.text('adentro'), findsNothing);
    expect(find.text('ir'), findsOneWidget);
    expect(back.moves, 0);
  });
}
