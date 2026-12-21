import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';

void main() {
  testWidgets('an unused probe expires without a request', (tester) async {
    final grant = (
      url: Uri.https('example.org', '/sample'),
      length: 900000,
      version: 'movie1',
    );
    final head = CloudHead.capture(grant, '"movie1"', [1, 2, 3]);
    final origin = CloudOrigin(
      CloudMedia(
        Uri.parse('naku-cloud:expired'),
        grant.url,
        grant.length,
        (_) async => throw StateError('unexpected resolution'),
        head: head,
      ),
    );
    final client = origin.client();
    try {
      await tester.pump(const Duration(seconds: 21));
      expect(await origin.takeHead(client, 128), isNull);
    } finally {
      client.close(force: true);
    }
  });
}
