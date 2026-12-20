import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

void main() {
  test('FakeSession avisa cuando cambia el usuario y no repite el actual', () async {
    final session = FakeSession('u1');
    final seen = <String?>[];
    final sub = session.changes.listen(seen.add);

    session.setUser('u1');
    session.setUser(null);
    session.setUser('u2');
    await pumpEventQueue();

    expect(session.currentUserId, 'u2');
    expect(seen, [null, 'u2']);
    await sub.cancel();
    session.dispose();
  });
}
