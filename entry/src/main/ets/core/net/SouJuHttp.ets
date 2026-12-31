// 搜剧影视 接口的 HTTP 客户端：按 Web 端 route-transport 的规则为每个 /v1/ 请求附加 HMAC-SHA256 签名头。
import { http } from '@kit.NetworkKit';
import { HmacSha256 } from './HmacSha256';

export class ApiException extends Error {
  code: number;
  retryAfter: number;

  constructor(code: number, message: string, retryAfter: number = 0) {
    super(message);
    this.code = code;
    this.retryAfter = retryAfter;
  }
}

export class SouJuHttp {
  static readonly BASE: string = 'https://bpz3.app';
  // 网页端（movie-search-frontend 1.0.0）内置的请求签名密钥，与 bundle 中一致。
  private static readonly SIGN_KEY: string = 'f39d73aa7a6426203cdee1ef17b31d3b7ea8c23f4c59c62a3a8aa0f39ee5e79d';
  private static readonly CLIENT_NAME: string = 'movie-search-frontend';
  private static readonly CLIENT_VERSION: string = '1.0.0';
  private static readonly BUILD_VERSION: string = 'aimovie-v2026.12.27.2-fast-route-d61f77da5103-web';
  private static readonly PROTOCOL_VERSION: string = '2026-07-05.library-v2.playback-v1';
  private static readonly SITE_HOST: string = 'bpz3.app';
  static readonly UA: string = 'Mozilla/5.0 (Linux; Android 14; HarmonyOS) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36 SouJuHarmony/0.1.30';

  // pathAndQuery 形如 /v1/browse/catalog?kind=movie&page=1；签名原文为 METHOD\n<path+query>\n<ts>\n<nonce>
  static signedHeaders(pathAndQuery: string, method: string = 'GET'): Record<string, string> {
    const ts: string = String(Date.now());
    const nonce: string = HmacSha256.randomNonce();
    const canonical: string = method.toUpperCase() + '\n' + pathAndQuery + '\n' + ts + '\n' + nonce;
    const sig: string = HmacSha256.hmacHex(SouJuHttp.SIGN_KEY, canonical);
    const headers: Record<string, string> = {};
    headers['x-ai-movie-client-name'] = SouJuHttp.CLIENT_NAME;
    headers['x-ai-movie-client-version'] = SouJuHttp.CLIENT_VERSION;
    headers['x-ai-movie-build-version'] = SouJuHttp.BUILD_VERSION;
    headers['x-ai-movie-protocol-version'] = SouJuHttp.PROTOCOL_VERSION;
    headers['X-AI-Movie-Site-Host'] = SouJuHttp.SITE_HOST;
    headers['x-ai-movie-timestamp'] = ts;
    headers['x-ai-movie-nonce'] = nonce;
    headers['x-ai-movie-signature'] = sig;
    headers['Origin'] = 'https://bpz3.app';
    headers['Referer'] = 'https://bpz3.app/';
    headers['Accept'] = 'application/json, text/plain, */*';
    headers['User-Agent'] = SouJuHttp.UA;
    return headers;
  }

  // 发起带签名的 GET 请求，返回响应文本；非 200 抛 ApiException。
  static async getText(pathAndQuery: string, timeoutMs: number): Promise<string> {
    const req = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: SouJuHttp.signedHeaders(pathAndQuery),
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await req.request(SouJuHttp.BASE + pathAndQuery, options);
      const code: number = resp.responseCode;
      const body: string = typeof resp.result === 'string' ? resp.result as string : '';
      if (code !== 200) {
        throw new ApiException(code, '接口返回 ' + code);
      }
      return body;
    } catch (e) {
      if (e instanceof ApiException) {
        throw e;
      }
      throw new ApiException(-1, '网络不可用，请检查网络连接');
    } finally {
      req.destroy();
    }
  }

  // 发起带签名的 POST JSON 请求，返回响应文本；成功状态码接受 200 / 201。
  static async postText(pathAndQuery: string, jsonBody: string, timeoutMs: number): Promise<string> {
    const req = http.createHttp();
    try {
      const headers: Record<string, string> = SouJuHttp.signedHeaders(pathAndQuery, 'POST');
      headers['content-type'] = 'application/json';
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: jsonBody,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await req.request(SouJuHttp.BASE + pathAndQuery, options);
      const code: number = resp.responseCode;
      const body: string = typeof resp.result === 'string' ? resp.result as string : '';
      if (code !== 200 && code !== 201) {
        throw new ApiException(code, '接口返回 ' + code);
      }
      return body;
    } catch (e) {
      if (e instanceof ApiException) {
        throw e;
      }
      throw new ApiException(-1, '网络不可用，请检查网络连接');
    } finally {
      req.destroy();
    }
  }
}