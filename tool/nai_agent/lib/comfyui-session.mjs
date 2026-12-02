import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { createAgentSession, DefaultResourceLoader, SessionManager, SettingsManager } from '@earendil-works/pi-coding-agent';
import { Type } from 'typebox';
import { domainTools } from './domain-tools.mjs';
import { createStudioModelRuntime, redactor } from './model.mjs';

export async function createComfyUISession({ config, cwd, agentDir, systemPrompt,
  extraToolNames = [], executeTool, acquireRequest, onSession, onExtensionError }) {
  const root = resolve(cwd), data = resolve(agentDir);
  await Promise.all([root, data].map(path => mkdir(path, { recursive: true })));
  const manager = SessionManager.inMemory(root);
  const { runtime, model } = await createStudioModelRuntime(config, { acquireRequest });
  const tool = (name, description, parameters) => ({
    name, label: name, description, parameters,
    async execute(id, params, signal) {
      const result = await executeTool(name, id, params, signal);
      // A valid draft is the completed artifact. Pi need not ask the model
      // for a second response before the user sees it.
      return name === 'comfyui_prepare_draft' ? { ...result, terminate: true } : result;
    },
  });
  const allowedExtras = new Set(Array.isArray(extraToolNames) ? extraToolNames : []);
  const tools = [
    tool('comfyui_generation_settings', 'Read the current user-selected preset and generation settings.',
      Type.Object({}, { additionalProperties: false })),
    tool('comfyui_prepare_draft', 'Prepare a prompt card for user review. Always write positive, negative, pass2_positive, and pass2_negative in English for ComfyUI generation, and provide concise Chinese translations in positive_zh, negative_zh, pass2_positive_zh, and pass2_negative_zh. Only call when preparing or updating an image generation draft; do NOT call for discussion, lookup-only answers, or text-only prompt requests without drawing. When dual_pass is enabled with separate prompts in comfyui_generation_settings, also provide pass2_positive and pass2_negative.',
      Type.Object({
        positive: Type.String({ minLength: 1, maxLength: 16000 }),
        negative: Type.String({ maxLength: 16000 }),
        positive_zh: Type.Optional(Type.String({ maxLength: 16000 })),
        negative_zh: Type.Optional(Type.String({ maxLength: 16000 })),
        pass2_positive: Type.Optional(Type.String({ maxLength: 16000 })),
        pass2_negative: Type.Optional(Type.String({ maxLength: 16000 })),
        pass2_positive_zh: Type.Optional(Type.String({ maxLength: 16000 })),
        pass2_negative_zh: Type.Optional(Type.String({ maxLength: 16000 })),
      }, { additionalProperties: false })),
    tool('comfyui_task_status', 'Read the status of the latest task the user approved in this chat.',
      Type.Object({}, { additionalProperties: false })),
    ...(allowedExtras.has('web_search') ? [
      tool('web_search', 'Search the general web and Chinese/English wikis without a browser. Returns titles, URLs, and snippets. Follow up with web_fetch to read page contents.',
        Type.Object({
          query: Type.String({ minLength: 1, maxLength: 400 }),
          limit: Type.Optional(Type.Integer({ minimum: 1, maximum: 10 })),
        }, { additionalProperties: false })),
    ] : []),
    ...(allowedExtras.has('web_fetch') ? [
      tool('web_fetch', 'Fetch and extract readable plain text from an http/https URL (such as a wiki or search result). Supports offset and limit paging.',
        Type.Object({
          url: Type.String({ minLength: 1, maxLength: 2048 }),
          offset: Type.Optional(Type.Integer({ minimum: 0 })),
          limit: Type.Optional(Type.Integer({ minimum: 200, maximum: 24000 })),
        }, { additionalProperties: false })),
    ] : []),
    ...(allowedExtras.has('image_read') ? [
      tool('image_read', 'Inspect one online image returned by online_gallery using its online:<source>:<work>:<page> image_id, or read the current workbench canvas image using image_id="selected". Set metadata_only=true to read dimensions/tags/metadata without pixels or vision.',
        Type.Object({ image_id: Type.Optional(Type.String()), path: Type.Optional(Type.String()), metadata_only: Type.Optional(Type.Boolean()) })),
    ] : []),
    ...domainTools.filter(definition => allowedExtras.has(definition.name))
      .map(definition => tool(definition.name, definition.description, definition.parameters)),
  ];
  const settingsManager = SettingsManager.inMemory({
    defaultTools: [], retry: { enabled: false }, compaction: { enabled: false },
    cacheWarming: 'off',
  });
  let prompt = systemPrompt;
  class WorkbenchResources extends DefaultResourceLoader {
    getSystemPrompt() { return prompt; }
  }
  const resourceLoader = new WorkbenchResources({
    cwd: root, agentDir: data, settingsManager,
    noExtensions: true, noSkills: true, noPromptTemplates: true,
    noThemes: true, noContextFiles: true,
    agentsFilesOverride: () => ({ agentsFiles: [] }),
    systemPromptOverride: () => prompt,
    appendSystemPromptOverride: () => [],
  });
  await resourceLoader.reload();
  const { session } = await createAgentSession({
    cwd: root, agentDir: data, model, modelRuntime: runtime, sessionManager: manager,
    settingsManager, resourceLoader, noTools: true, customTools: tools,
    thinkingLevel: config.thinkingLevel ?? 'off',
  });
  session.setActiveToolsByName(tools.map(tool => tool.name));
  onSession?.(session);
  let binding;
  return {
    session, manager, model, redact: redactor(config), sessionDirectory: data,
    bind: () => binding ??= session.bindExtensions({ mode: 'rpc', onError: onExtensionError }),
    close: async () => { try { await session.abort(); } finally { session.dispose(); } },
    getPermissionMode: () => 'auto', setPermissionMode: () => {}, cancelExtensionUi: () => {},
    contextWindowKnown: false, extensions: [], skills: [],
    setThinkingLevel(level) {
      session.setThinkingLevel(level);
    },
    setSystemPrompt(text) {
      if (typeof text !== 'string' || !text.trim()) throw new Error('Workbench system prompt is required');
      prompt = text;
      session.setActiveToolsByName(session.getActiveToolNames());
    },
  };
}
