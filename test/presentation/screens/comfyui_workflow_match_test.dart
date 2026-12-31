import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/penna/data/models/app_config.dart';
import 'package:nai_launcher/penna/core/harness/providers/llm_http.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workflow_match.dart';

void main() {
  const profiles = [
    LlmProfile(
      id: 'off',
      name: 'Disabled',
      baseUrl: 'https://off.invalid',
      model: 'never',
      enabled: false,
    ),
    LlmProfile(
      id: 'a',
      name: 'First',
      baseUrl: 'https://a.invalid',
      model: 'alpha',
    ),
    LlmProfile(
      id: 'b',
      name: 'Selected',
      baseUrl: 'https://b.invalid',
      model: 'beta, gamma',
    ),
  ];
  final calls = <String>[];
  setUp(calls.clear);
  Future<Map<String, dynamic>> run(
    AppConfig cfg, {
    String? success,
  }) => matchWorkflow(
    cfg,
    const {'graph': 'fake'},
    onTrying: (_) {},
    grokToken: (_) async => throw StateError('unexpected'),
    send: (req) async* {
      calls.add(req.model);
      if (req.model != success)
        throw const LlmException('secret body', status: 402);
      yield '<think>reason</think>\n{"width":{"node":"42","input":"width"}}';
    },
  );
  test(
    'pinned provider and model take precedence and next click observes new config',
    () async {
      const cfg = AppConfig(
        llms: profiles,
        activeLlmId: 'b',
        activeModel: 'gamma',
      );
      expect((await run(cfg, success: 'gamma'))['width']['node'], '42');
      await run(const AppConfig(llms: profiles), success: 'alpha');
      expect(calls, ['gamma', 'alpha']);
    },
  );
  test('other provider on 402, skips disabled and sibling models', () async {
    await run(
      const AppConfig(llms: profiles, activeLlmId: 'b'),
      success: 'alpha',
    );
    expect(calls, ['beta', 'alpha']);
  });
  test('provider-only uses sibling, never switches providers', () async {
    await run(
      const AppConfig(
        llms: profiles,
        activeLlmId: 'b',
        failover: failoverProvider,
      ),
      success: 'gamma',
    );
    expect(calls, ['beta', 'gamma']);
  });
  test(
    'no switching, retry once, report provider, model and status only',
    () async {
      await expectLater(
        run(
          const AppConfig(
            llms: profiles,
            activeLlmId: 'b',
            failover: failoverOff,
            llmRetries: 1,
          ),
        ),
        throwsA(
          isA<WorkflowMatchFailure>()
              .having((e) => e.paymentRequired, '402', true)
              .having(
                (e) => e.detail,
                'summary',
                allOf(
                  contains('Selected · beta'),
                  contains('HTTP 402'),
                  isNot(contains('secret body')),
                ),
              ),
        ),
      );
      expect(calls, ['beta', 'beta']);
    },
  );
  test('errors identify every attempted interface', () async {
    await expectLater(
      run(const AppConfig(llms: profiles)),
      throwsA(
        isA<WorkflowMatchFailure>().having(
          (e) => e.detail,
          'summary',
          'First · alpha · HTTP 402\nSelected · beta · HTTP 402',
        ),
      ),
    );
  });
  test('no legacy provider fallback without configured models', () async {
    await expectLater(
      run(const AppConfig()),
      throwsA(isA<WorkflowMatchFailure>()),
    );
    expect(calls, isEmpty);
  });
}
