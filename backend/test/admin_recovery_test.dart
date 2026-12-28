import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

void main() {
  test(
    'offline admin recovery code hashes, resets password, rotates, and locks out',
    () async {
      final db = AppDatabase.inMemoryForTests();
      final store = ShopBillStore(db: db, deviceId: 'DEV-REC', seriesCode: 'A');
      try {
        final admin = await store.registerInitialAdmin(
          shopName: 'Recovery Test Shop',
          username: 'owner',
          fullName: 'Shop Owner',
          password: 'OldPassword1',
        );

        final firstCode = await store.issueAdminRecoveryCode(actor: admin);
        expect(firstCode, startsWith('SBREC-'));

        // Stored hash must not contain plaintext recovery code.
        final storedHash = await store.getSetting('admin_recovery_hash');
        expect(storedHash, isNotNull);
        expect(storedHash, isNot(contains(firstCode)));

        // Reset works even with lowercase / missing hyphens.
        final secondCode = await store.resetAdminPasswordWithRecoveryCode(
          username: 'owner',
          recoveryCode: firstCode.toLowerCase().replaceAll('-', ' '),
          newPassword: 'NewPassword2',
        );
        expect(secondCode, isNot(equals(firstCode)));

        // New password signs in; old password fails.
        await expectLater(
          store.login(username: 'owner', password: 'OldPassword1'),
          throwsA(anything),
        );
        final loggedIn = await store.login(
          username: 'owner',
          password: 'NewPassword2',
        );
        expect(loggedIn.id, admin.id);

        // Old recovery code is invalidated after rotation.
        await expectLater(
          store.resetAdminPasswordWithRecoveryCode(
            username: 'owner',
            recoveryCode: firstCode,
            newPassword: 'ThirdPassword3',
          ),
          throwsA(isA<StateError>()),
        );

        // 5 failed attempts trigger lockout.
        for (var i = 0; i < 4; i++) {
          await expectLater(
            store.resetAdminPasswordWithRecoveryCode(
              username: 'owner',
              recoveryCode: 'SBREC-WRONG-$i',
              newPassword: 'ThirdPassword3',
            ),
            throwsA(isA<StateError>()),
          );
        }
        await expectLater(
          store.resetAdminPasswordWithRecoveryCode(
            username: 'owner',
            recoveryCode: secondCode,
            newPassword: 'ThirdPassword3',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('Too many failed'),
            ),
          ),
        );
      } finally {
        await db.close();
      }
    },
  );
}
