// test/infra/sync/store/hive_job_store_contract_test.dart
//
// SYNC-21 (mobile#30): el `HiveJobStore` pasa el mismo contrato que el almacén
// en memoria, con todo lo que sigue valiendo después de cerrar y reabrir el box.

import 'dart:io';

import 'package:gpg/infra/sync/store/hive_job_store.dart';
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

void main() {
  late Directory dir;
  var created = 0;

  Future<HiveJobStore> open() async =>
      (await HiveJobStore.open(directoryPath: dir.path)).store;

  Future<HiveJobStore> create() async {
    dir = await Directory.systemTemp.createTemp('hive_job_store_${created++}_');
    Hive.init(dir.path);
    return open();
  }

  Future<void> dispose(JobStore store) async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<JobStore> reopen(JobStore store) async {
    await (store as HiveJobStore).close();
    return open();
  }

  runJobStoreContract(
    'Hive',
    create,
    dispose: dispose,
    reopen: reopen,
  );

  runJobStoreContract(
    'Hive, cifrado',
    () async {
      dir = await Directory.systemTemp.createTemp(
        'hive_job_store_${created++}_',
      );
      Hive.init(dir.path);
      final cipher = HiveAesCipher(Hive.generateSecureKey());
      cipherForReopen = cipher;
      return (await HiveJobStore.open(
        directoryPath: dir.path,
        encryptionCipher: cipher,
      )).store;
    },
    dispose: dispose,
    reopen: (store) async {
      await (store as HiveJobStore).close();
      return (await HiveJobStore.open(
        directoryPath: dir.path,
        encryptionCipher: cipherForReopen,
      )).store;
    },
  );
}

HiveCipher? cipherForReopen;
