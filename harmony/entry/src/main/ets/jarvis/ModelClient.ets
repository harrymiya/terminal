import http from '@ohos.net.http';
import { decodeUtf8 } from '../util/Utf8';
import { JarvisRuntimeConfig } from './JarvisConfig';
import { normalizeModelEndpoint } from './JarvisPolicy';

/** HTTPS-only OpenAI-compatible JSON chat client used by Jarvis. */
export class ModelClient {
  async complete(config: JarvisRuntimeConfig, prompt: string): Promise<string> {
    const endpoint: string | undefined = normalizeModelEndpoint(config.apiUrl);
    if (endpoint === undefined) throw new Error('模型 API 地址必须是有效的 HTTPS 地址，且不能带查询参数。');
    if (config.apiKey.trim().length === 0 || /\s/.test(config.apiKey)) throw new Error('请在设置中填写模型 API Key。');
    if (config.apiName.trim().length === 0) throw new Error('请在设置中填写 API 模型名称。');

    const request: http.HttpRequest = http.createHttp();
    const userMessage: ModelMessage = { role: 'user', content: prompt };
    const messages: ModelMessage[] = [userMessage];
    const responseFormat: ModelResponseFormat = { type: 'json_object' };
    const payload: ModelPayload = {
      model: config.apiName.trim(),
      stream: false,
      max_tokens: 900,
      response_format: responseFormat,
      messages
    };
    const host: string = endpoint.toLowerCase();
    if (host.indexOf('api.deepseek.com') >= 0) payload.thinking = { type: 'disabled' };
    else if (host.indexOf('siliconflow') >= 0) payload.enable_thinking = false;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: {
        Accept: 'application/json',
        'Content-Type': 'application/json; charset=utf-8',
        Authorization: `Bearer ${config.apiKey}`
      },
      connectTimeout: 6000,
      readTimeout: 18000,
      usingCache: false,
      maxRedirects: 0,
      reuseConnections: false,
      body: JSON.stringify(payload)
    };
    try {
      const response: http.HttpResponse = await request.request(endpoint, options);
      const status: number = Number(response.responseCode);
      const raw: string = responseText(response.result);
      if (status < 200 || status >= 300) throw new Error(modelHttpError(status));
      const decoded = JSON.parse(raw) as ModelResponse;
      const content: string | undefined = decoded.choices?.[0]?.message?.content;
      if (content === undefined || content.trim().length === 0) throw new Error('模型 API 返回内容为空。');
      return content;
    } catch (error) {
      if (error instanceof Error && error.message.startsWith('模型 API')) throw error;
      if (error instanceof Error && error.message.indexOf('timed out') >= 0) throw new Error('模型 API 响应超时，请稍后再试。');
      if (error instanceof Error) throw new Error(`无法连接模型 API：${error.message}`);
      throw new Error('模型 API 返回了无法识别的响应。');
    } finally {
      request.destroy();
    }
  }
}

interface ModelMessage {
  role: string;
  content: string;
}

interface ModelResponseFormat { type: string; }
interface ModelThinking { type: string; }

interface ModelPayload {
  model: string;
  stream: boolean;
  max_tokens: number;
  response_format: ModelResponseFormat;
  messages: ModelMessage[];
  thinking?: ModelThinking;
  enable_thinking?: boolean;
}

interface ModelResponse {
  choices?: ModelChoice[];
}

interface ModelChoice {
  message?: ModelMessage;
}

function responseText(result: string | Object | ArrayBuffer): string {
  if (typeof result === 'string') return result;
  if (result instanceof ArrayBuffer) return decodeUtf8(new Uint8Array(result));
  return JSON.stringify(result);
}

function modelHttpError(status: number): string {
  if (status === 401 || status === 403) return `模型 API 拒绝认证（HTTP ${status}），请检查 API Key 和权限。`;
  if (status === 402) return '模型 API 余额不足（HTTP 402）。';
  if (status === 429) return '模型 API 请求过于频繁，请稍后再试（HTTP 429）。';
  if (status === 400 || status === 404 || status === 422) return `模型 API 无法处理请求（HTTP ${status}），请检查模型名称和接口地址。`;
  return `模型 API 请求失败（HTTP ${status}）。`;
}
