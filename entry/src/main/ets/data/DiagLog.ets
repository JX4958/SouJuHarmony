// 诊断日志模块：内存 + 应用沙箱文件双写，支持开关、查看、清空与导出到用户自选位置。
import { fileIo } from '@kit.CoreFileKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export class DiagLog {
  private static ctx: common.Context | null = null;
  private static pref: preferences.Preferences | null = null;
  private static lines: string[] = [];
  private static enabled: boolean = true;
  private static readonly MAX_LINES: number = 600;
  private static logFile: string = '';

  static init(ctx: common.Context): void {
    DiagLog.ctx = ctx;
    DiagLog.logFile = ctx.filesDir + '/souju_diag.log';
    try {
      DiagLog.pref = preferences.getPreferencesSync(ctx, { name: 'souju_diag_prefs' });
      const raw: preferences.ValueType = DiagLog.pref.getSync('diag_enabled', true);
      DiagLog.enabled = typeof raw === 'boolean' ? raw as boolean : true;
    } catch (e) {
      DiagLog.pref = null;
    }
    DiagLog.loadFromFile();
    DiagLog.add('app', '诊断日志模块已启动，开关状态=' + (DiagLog.enabled ? '开启' : '关闭'));
  }

  private static loadFromFile(): void {
    try {
      if (!fileIo.accessSync(DiagLog.logFile)) {
        return;
      }
      const st = fileIo.statSync(DiagLog.logFile);
      if (st.size <= 0) {
        return;
      }
      const readSize: number = Math.min(st.size, 96 * 1024);
      const fd = fileIo.openSync(DiagLog.logFile, fileIo.OpenMode.READ_ONLY);
      try {
        const buf = new ArrayBuffer(readSize);
        const len: number = fileIo.readSync(fd.fd, buf, { offset: st.size - readSize });
        const u8 = new Uint8Array(buf.slice(0, len));
        let text: string = '';
        // 逐段解码 UTF-8（兼容多字节汉字边界）
        for (let i = 0; i < u8.length; i++) {
          const b: number = u8[i];
          if (b < 0x80) {
            text += String.fromCharCode(b);
          } else if (b < 0xE0 && i + 1 < u8.length) {
            text += String.fromCharCode(((b & 0x1F) << 6) | (u8[i + 1] & 0x3F));
            i += 1;
          } else if (b < 0xF0 && i + 2 < u8.length) {
            text += String.fromCharCode(((b & 0x0F) << 12) | ((u8[i + 1] & 0x3F) << 6) | (u8[i + 2] & 0x3F));
            i += 2;
          } else if (i + 3 < u8.length) {
            let cp: number = ((b & 0x07) << 18) | ((u8[i + 1] & 0x3F) << 12) | ((u8[i + 2] & 0x3F) << 6) | (u8[i + 3] & 0x3F);
            cp -= 0x10000;
            text += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
            i += 3;
          }
        }
        const arr: string[] = text.split('\n').filter((s: string): boolean => s.trim().length > 0);
        DiagLog.lines = arr.slice(-DiagLog.MAX_LINES);
      } finally {
        fileIo.closeSync(fd);
      }
    } catch (e) {
      DiagLog.lines = [];
    }
  }

  static isEnabled(): boolean {
    return DiagLog.enabled;
  }

  static setEnabled(v: boolean): void {
    DiagLog.enabled = v;
    try {
      if (DiagLog.pref !== null) {
        DiagLog.pref.putSync('diag_enabled', v);
        DiagLog.pref.flush();
      }
    } catch (e) {
      // 忽略偏好写入异常
    }
    DiagLog.add('setting', '诊断日志开关切换为：' + (v ? '开启' : '关闭'));
  }

  private static stamp(): string {
    const d = new Date();
    const p = (n: number): string => (n < 10 ? '0' + String(n) : String(n));
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
  }

  static add(tag: string, msg: string): void {
    const line: string = `[${DiagLog.stamp()}] [${tag}] ${msg}`;
    DiagLog.lines.push(line);
    if (DiagLog.lines.length > DiagLog.MAX_LINES) {
      DiagLog.lines = DiagLog.lines.slice(-DiagLog.MAX_LINES);
    }
    if (DiagLog.enabled) {
      DiagLog.appendToFile(line + '\n');
    }
  }

  private static appendToFile(text: string): void {
    if (DiagLog.logFile.length === 0) {
      return;
    }
    try {
      // 文件超过 256KB 时截断重写当前缓存，避免无限膨胀
      if (fileIo.accessSync(DiagLog.logFile) && fileIo.statSync(DiagLog.logFile).size > 256 * 1024) {
        DiagLog.rewriteFile();
        return;
      }
      const f = fileIo.openSync(DiagLog.logFile, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.APPEND);
      try {
        fileIo.writeSync(f.fd, text);
      } finally {
        fileIo.closeSync(f);
      }
    } catch (e) {
      // 沙箱写入异常不影响主流程
    }
  }

  private static rewriteFile(): void {
    if (DiagLog.logFile.length === 0) {
      return;
    }
    try {
      const f = fileIo.openSync(DiagLog.logFile, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(f.fd, DiagLog.getAllText());
      } finally {
        fileIo.closeSync(f);
      }
    } catch (e) {
      // 忽略
    }
  }

  static getLines(): string[] {
    return DiagLog.lines.slice();
  }

  static getAllText(): string {
    const header: string =
      `搜剧AI 鸿蒙版 诊断日志\n生成时间: ${DiagLog.stamp()}\n版本: 1.58\n日志开关: ${DiagLog.enabled ? '开启' : '关闭'}\n` +
      '------------------------------------------------------------\n';
    return header + DiagLog.lines.join('\n') + '\n';
  }

  static sizeBytes(): number {
    try {
      if (fileIo.accessSync(DiagLog.logFile)) {
        return fileIo.statSync(DiagLog.logFile).size;
      }
    } catch (e) {
      // 忽略
    }
    return DiagLog.getAllText().length;
  }

  static clear(): void {
    DiagLog.lines = [];
    try {
      if (DiagLog.logFile.length > 0) {
        const f = fileIo.openSync(DiagLog.logFile, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
        fileIo.closeSync(f);
      }
    } catch (e) {
      // 忽略
    }
    DiagLog.add('log', '用户清空了诊断日志');
  }

  // 将日志写入 DocumentViewPicker 返回的目标文件 URI（用户自选导出位置）
  static exportToUri(uri: string): boolean {
    try {
      const f = fileIo.openSync(uri, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(f.fd, DiagLog.getAllText());
      } finally {
        fileIo.closeSync(f);
      }
      DiagLog.add('export', '诊断日志已导出至：' + uri);
      return true;
    } catch (e) {
      DiagLog.add('export_error', '诊断日志导出失败：' + uri);
      return false;
    }
  }
}
