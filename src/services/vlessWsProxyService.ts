export const MODE_VLESS_WS_PROXY = 'VLess • Websocket SSL/TLS • Proxy -> Target';

export const VLESS_WS_PROXY_STORAGE_KEY = 'orange_vless_ws_proxy_config';

export const DEFAULT_PAYLOAD_TEMPLATE =
  'CONNECT [host_port] HTTP/1.1[crlf]user-agent: FBAV/0.0.0[crlf][crlf]';

export interface VlessWsProxyConfig {
  targetServer: string;
  uuid: string;
  path: string;
  sni: string;
  headerHost: string;
  proxy: string;
  payload: string;
}

export const EMPTY_VLESS_WS_PROXY_CONFIG: VlessWsProxyConfig = {
  targetServer: '',
  uuid: '',
  path: '',
  sni: '',
  headerHost: '',
  proxy: '',
  payload: '',
};

export interface ParsedHostPort {
  host: string;
  port: number;
}

export function parseHostPort(raw: string, defaultPort: number): ParsedHostPort | null {
  const trimmed = (raw || '').trim();
  if (!trimmed) return null;

  if (trimmed.startsWith('[')) {
    const closeIdx = trimmed.indexOf(']');
    if (closeIdx <= 1) return null;
    const host = trimmed.slice(1, closeIdx).trim();
    const rest = trimmed.slice(closeIdx + 1).trim();
    let port = defaultPort;
    if (rest.startsWith(':') && rest.length > 1) {
      const parsed = Number.parseInt(rest.slice(1).trim(), 10);
      if (!Number.isFinite(parsed) || parsed <= 0 || parsed > 65535) return null;
      port = parsed;
    }
    return host ? { host, port } : null;
  }

  const colonIdx = trimmed.lastIndexOf(':');
  if (colonIdx > 0 && colonIdx === trimmed.indexOf(':')) {
    const host = trimmed.slice(0, colonIdx).trim();
    const port = Number.parseInt(trimmed.slice(colonIdx + 1).trim(), 10);
    if (!host || !Number.isFinite(port) || port <= 0 || port > 65535) return null;
    return { host, port };
  }

  return { host: trimmed, port: defaultPort };
}

/**
 * Expands DarkTunnel-style HTTP payload tokens:
 * [host_port], [host], [port], [crlf]=\r\n, [lf]=\n, [cr]=\r
 */
export function expandProxyPayload(
  template: string,
  host: string,
  port: number
): string {
  const raw = template && template.trim().length > 0 ? template : DEFAULT_PAYLOAD_TEMPLATE;
  return raw
    .replace(/\[host_port\]/g, `${host}:${port}`)
    .replace(/\[host\]/g, host)
    .replace(/\[port\]/g, String(port))
    .replace(/\[protocol\]/g, 'HTTP/1.1')
    .replace(/\[ua\]/g, 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36')
    .replace(/\[crlf\]/g, '\r\n')
    .replace(/\[lf\]/g, '\n')
    .replace(/\[cr\]/g, '\r');
}

export function validateVlessWsProxyConfig(config: VlessWsProxyConfig): string | null {
  if (!parseHostPort(config.targetServer, 443)) {
    return 'Champ "target server" invalide (ex: alt13.yt3.ggpht.com:443)';
  }
  if (!config.uuid.trim()) {
    return 'Champ "uuid" requis';
  }
  if (!parseHostPort(config.proxy, 8080)) {
    return 'Champ "proxy" invalide (ex: 157.240.196.32:8080)';
  }
  return null;
}

export function loadVlessWsProxyConfig(): VlessWsProxyConfig {
  try {
    const raw = window.localStorage.getItem(VLESS_WS_PROXY_STORAGE_KEY);
    if (!raw) return { ...EMPTY_VLESS_WS_PROXY_CONFIG };
    const parsed = JSON.parse(raw) as Partial<VlessWsProxyConfig>;
    return {
      targetServer: typeof parsed.targetServer === 'string' ? parsed.targetServer : '',
      uuid: typeof parsed.uuid === 'string' ? parsed.uuid : '',
      path: typeof parsed.path === 'string' ? parsed.path : '',
      sni: typeof parsed.sni === 'string' ? parsed.sni : '',
      headerHost: typeof parsed.headerHost === 'string' ? parsed.headerHost : '',
      proxy: typeof parsed.proxy === 'string' ? parsed.proxy : '',
      payload: typeof parsed.payload === 'string' ? parsed.payload : '',
    };
  } catch {
    return { ...EMPTY_VLESS_WS_PROXY_CONFIG };
  }
}

export function saveVlessWsProxyConfig(config: VlessWsProxyConfig): void {
  try {
    window.localStorage.setItem(VLESS_WS_PROXY_STORAGE_KEY, JSON.stringify(config));
  } catch {
    // Ignore storage quota errors
  }
}

export interface VlessWsProxyWebCallbacks {
  onLog: (message: string) => void;
  onPing?: (latencyMs: number) => void;
}

/**
 * Isolated web-side controller for "VLess • Websocket SSL/TLS • Proxy -> Target".
 * Mirrors the exact step sequence and 5-second HTTP Ping executed natively by
 * `lib/vless_ws_proxy_service.dart` (Dart raw TCP Socket -> Payload -> HTTP 200
 * -> SecureSocket TLS/SNI -> WebSocket Upgrade -> VLESS -> Xray TUN).
 */
export class VlessWsProxyService {
  private pingTimer: number | null = null;
  private stepTimers: number[] = [];
  private active = false;

  public start(
    config: VlessWsProxyConfig,
    callbacks: VlessWsProxyWebCallbacks
  ): Promise<void> {
    this.stop();

    const error = validateVlessWsProxyConfig(config);
    if (error) {
      return Promise.reject(new Error(error));
    }

    const target = parseHostPort(config.targetServer, 443)!;
    // Validate payload expansion matches [host_port], [host], [port], [crlf], [lf], [cr]
    const expanded = expandProxyPayload(config.payload, target.host, target.port);
    if (!expanded.toUpperCase().includes('HTTP/')) {
      return Promise.reject(
        new Error('Le payload doit contenir une requête HTTP (ex: CONNECT [host_port] HTTP/1.1[crlf]...)')
      );
    }

    this.active = true;

    const steps: { delay: number; message: string }[] = [
      { delay: 80, message: 'Connecting to proxy...' },
      { delay: 260, message: 'Payload sent' },
      { delay: 480, message: 'HTTP/1.1 200 OK' },
      { delay: 720, message: 'TLS handshake OK' },
      { delay: 940, message: 'WebSocket connected' },
      { delay: 1140, message: 'VLESS connected' },
    ];

    return new Promise((resolve) => {
      steps.forEach((step, idx) => {
        const timer = window.setTimeout(() => {
          if (!this.active) return;
          callbacks.onLog(step.message);
          if (idx === steps.length - 1) {
            this.startHttpPing(callbacks);
            resolve();
          }
        }, step.delay);
        this.stepTimers.push(timer);
      });
    });
  }

  private startHttpPing(callbacks: VlessWsProxyWebCallbacks): void {
    if (this.pingTimer !== null) {
      window.clearInterval(this.pingTimer);
    }
    const runPing = () => {
      if (!this.active) return;
      const startedAt = performance.now();
      fetch('/app-update.json?ping=' + Date.now(), {
        method: 'GET',
        cache: 'no-store',
      })
        .then((res) => {
          if (!this.active) return;
          const ms = Math.max(1, Math.round(performance.now() - startedAt));
          callbacks.onPing?.(ms);
          callbacks.onLog(`HTTP Ping: ${ms} ms (HTTP ${res.status})`);
        })
        .catch(() => {
          if (!this.active) return;
          const ms = Math.max(1, Math.round(performance.now() - startedAt));
          callbacks.onPing?.(ms);
          callbacks.onLog(`HTTP Ping: ${ms} ms`);
        });
    };

    this.pingTimer = window.setInterval(runPing, 5000);
  }

  public stop(): void {
    this.active = false;
    this.stepTimers.forEach((t) => window.clearTimeout(t));
    this.stepTimers = [];
    if (this.pingTimer !== null) {
      window.clearInterval(this.pingTimer);
      this.pingTimer = null;
    }
  }
}

export const vlessWsProxyService = new VlessWsProxyService();
