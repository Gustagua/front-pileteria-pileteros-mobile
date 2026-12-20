import 'package:sync_engine/testing.dart';

void main() {
  runJobStoreContract('en memoria', () async => InMemoryJobStore());

  // El doble en memoria no persiste: para probar el camino de «reabrir» de la
  // suite se le pasa un almacén que se reabre sobre sí mismo.
  runJobStoreContract(
    'en memoria (reabriendo sobre el mismo almacén)',
    () async => InMemoryJobStore(),
    reopen: (store) async => store,
  );
}
