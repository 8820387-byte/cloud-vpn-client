import 'dart:io';
import 'dart:typed_data';
import 'package:fl_clash/common/private_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'private migration only accepts exact production URLs and single identifiers',
      () {
    final id = 'a' * 32;
    final source = 'https://cloud.ihezu.me/s/$id';
    expect(profileCredential(source) == id, isTrue);
    expect(
        profileCredential(
                'https://cloud.ihezu.me/api/v1/client/subscribe?token=$id') ==
            id,
        isTrue);
    for (final bad in [
      source.replaceFirst('https', 'http'),
      source.replaceFirst('.me/', '.me@external.invalid/'),
      '$source?token=$id',
      '$source?flag=flclash&flag=clashmeta',
      '$source#fragment',
      '$source?proxies=x',
      source.replaceFirst('/s/', '/s/one6-')
    ]) {
      expect(profileCredential(bad) == null, isTrue);
    }
    expect(profileHosts('invalid.example').length, 1);
    expect(profileHosts('cloud.ihezu.me').length, 1);
    expect(profileHosts('mirror.ihezu.me').length, 1);
    expect(profileHosts(), ['api.lmtcloud.xyz', 'api2.lmtcloud.xyz:8443']);
    expect(Uri.https(profileHosts().last, '/nft/api/v1/profile').port, 8443);
  });
  test('outage tries a single backup, auth failures never retry', () async {
    for (final retry in [true, false]) {
      var n = 0;
      final future = tryProfileHosts(['a', 'b'], (h) async {
        n++;
        if (h == 'a') {
          throw ProfileUnavailable(canRetry: retry);
        }
        return ProfilePayload(Uint8List(2), '');
      });
      if (retry) {
        await future;
      } else {
        await expectLater(future, throwsA(isA<ProfileUnavailable>()));
      }
      expect(n, retry ? 2 : 1);
    }
  });
  test('cancelled, empty and stale updates preserve the old file', () async {
    final dir = await Directory.systemTemp.createTemp('cloud-file-');
    addTearDown(() => dir.delete(recursive: true));
    final previous = File('${dir.path}/user.yaml');
    await previous.writeAsBytes([1, 2]);
    final next = Uint8List.fromList([3, 4]);
    var calls = 0;
    expect(await replaceProfile(previous, next, () => ++calls < 2), isFalse);
    await expectLater(replaceProfile(previous, Uint8List(0), null),
        throwsA(isA<ProfileUnavailable>()));
    expect(await previous.readAsBytes(), [1, 2]);
    expect(dir.listSync().length, 1);
    expect(await replaceProfile(previous, next, null), isTrue);
    expect(await previous.readAsBytes(), [3, 4]);
    expect(dir.listSync().length, 1);
  });
}
