import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/penna/core/harness/providers/llm_http.dart';
import 'package:nai_launcher/penna/ui/features/studio/studio_view_model.dart';

void main() {
  const req = LlmRequest(
    baseUrl: 'https://example.org',
    model: 'demo',
    apiKey: '',
    messages: [],
  );
  const chain = [('primary', req), ('backup', req)];
  test('empty and failed first model use next configured candidate', () async {
    for (final fail in [true, false]) {
      int n = 0;
      final title = await requestBlockTitle(
        chain,
        (_) async* {
          if (n++ == 0) {
            if (fail) throw const LlmException('fake', status: 402);
            yield '<think>planning</think>';
          } else {
            yield '“春日逆光”';
          }
        },
        sameVendor: true,
        retries: 0,
      );
      expect(title, '春日逆光');
      expect(n, 2);
    }
  });
  test('retries are respected and errors are sanitized', () async {
    int n = 0;
    await expectLater(
      requestBlockTitle(
        [chain.first],
        (_) async* {
          n++;
          throw const LlmException('private details', status: 401);
        },
        sameVendor: false,
        retries: 1,
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'safe error',
          allOf(contains('鉴权失败'), isNot(contains('private details'))),
        ),
      ),
    );
    expect(n, 2);
  });
}
