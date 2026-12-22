/// Dobles en memoria de cada puerto y la suite de contrato del almacén.
///
/// Es lo que usan los tests del motor y los de cada adaptador de la app. Trae
/// `package:test`: no se importa desde `lib/` de la app.
library;

export 'src/testing/fake_clock.dart';
export 'src/testing/fake_connectivity.dart';
export 'src/testing/fake_job_transport.dart';
export 'src/testing/fake_photo_upload_policy.dart';
export 'src/testing/fake_session.dart';
export 'src/testing/in_memory_job_store.dart';
export 'src/testing/in_memory_progress.dart';
export 'src/testing/in_memory_triggers.dart';
export 'src/testing/job_store_contract.dart';
