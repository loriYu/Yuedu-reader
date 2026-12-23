import Foundation
import WebKit

/// fa 页引导层：从原 AO3Mirror 平移，在文档起始/结束注入原生脚本与打底 CSS。
///
/// 原仓 fa.html 运行时依赖一组由原生注入的全局变量（`__faRaf` 节流调度、`__faPerf`
/// 性能计数、`__faSuspend/__faResume` 挂起钩子、`__faStatus` 探针），缺注入时页面会
/// 报 `Can't find variable: __faRaf` 并打不开。
///
/// 阶段3 范围：只做启动引导 + 透明底/字号/挂起态打底样式；皮肤 JSON 切换、壁纸、
/// 批量删并、备份恢复、投递等旧链路留后续阶段。
enum Ao3Bootstrap {

    /// 打底 CSS：透明底、输入框 16px、底部预留胶囊间距、深色底、挂起态压动画。
    private static let baseCSS = """
    .fa-progress{margin:8px 0 2px}
    .fa-progress-row{font-size:12px;color:var(--muted,#77776f);margin-bottom:3px}
    .fa-progress-track{height:5px;border-radius:3px;background:var(--line,#e9e4da);overflow:hidden}
    .fa-progress-fill{height:5px;border-radius:3px;background:var(--accent,#657b70)}
    .fa-meta{font-size:12px;color:var(--muted,#77776f);margin:2px 0 4px}
    .fa-del{color:#b3403a;border:0;background:none;font-size:13px;padding:4px 8px;cursor:pointer}
    .fa-deliver{color:#3f6f5f;border:0;background:none;font-size:13px;padding:4px 8px;cursor:pointer}
    body{background:transparent !important;-webkit-text-size-adjust:100%;text-size-adjust:100%}
    .shell,main,#view{background:transparent !important}
    #view{padding-bottom:112px !important}
    body.dark{background:#202421 !important;color:#e8e8df !important}
    body.dark .shell,body.dark main,body.dark #view{background:#202421 !important}
    body.dark .side,body.dark header.top{background:#292e2a !important}
    body.dark .work{background:#292e2a !important}
    body.dark input,body.dark select,body.dark textarea{background:#202421 !important;color:#e8e8df !important}
    input,select,textarea{font-size:16px !important}
    .fic-wallpaper,.fic-wallpaper-layer,.fic-wallpaper-fill{display:none !important}
    body[data-a69-bg-system]::before{background-image:none !important}
    #fic-startup{display:none !important}
    body.fa-suspended *, body.fa-suspended *::before, body.fa-suspended *::after{animation:none !important;transition:none !important}
    /* 内嵌后落空的本地导入/备份入口隐藏；主题与皮肤设置保留。 */
    .global-import, button[data-nav="import"]{display:none !important}
    #export,#full-export,#full-restore,#full-merge,#migrate,[data-pick="backup"]{display:none !important}
    """

    /// 侧边/品牌栏毛玻璃半透兜底。
    private static let sideGlassCSS = """
    .side{background-color:rgba(255,255,255,0.5) !important;-webkit-backdrop-filter:blur(12px);backdrop-filter:blur(12px);border:0 !important;box-shadow:none !important}
    .brandbar{background:transparent !important}
    body.dark .side{background-color:rgba(32,32,32,0.65) !important}
    body.dark .brandbar{background:transparent !important}
    """

    /// 把 CSS 包成 JS 模板字符串字面量（反引号），兜底转义反引号/反斜杠/`${`。
    private static func cssTemplate(_ s: String) -> String {
        var esc = s.replacingOccurrences(of: "\\", with: "\\\\")
        esc = esc.replacingOccurrences(of: "`", with: "\\`")
        esc = esc.replacingOccurrences(of: "${", with: "\\${")
        return "`\(esc)`"
    }

    /// 文档起始注入：定义原生全局钩子、注入打底 CSS、锁 viewport、挂错误上报。
    static var startScript: String {
        let css = cssTemplate(baseCSS + sideGlassCSS)
        return """
        (function(){
          try {
            function __faDiag(payload) {
              try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'diag', message: JSON.stringify(payload) }); } catch (_) {}
            }
            __faDiag({ boot: 'start', raf: typeof window.requestAnimationFrame });

            var __faSuspended = false;
            globalThis.__faIntervals = [];
            globalThis.__faPerf = { mo: 0, apply: 0, render: 0, raf: 0, rafBy: {}, start: Date.now(), nodes: {} };

            // 调度钩子：优先原生 rAF，缺失时回退 16ms 定时器；globalThis/window 双挂。
            var _raf = window.requestAnimationFrame && window.requestAnimationFrame.bind(window);
            var _timer = function (cb) { return setTimeout(function () { cb(Date.now()); }, 16); };
            var _sched = _raf || _timer;
            globalThis.__faRaf = function (tag, cb) {
              try { globalThis.__faPerf.raf++; globalThis.__faPerf.rafBy[tag] = (globalThis.__faPerf.rafBy[tag] || 0) + 1; } catch (_) {}
              return _sched(cb);
            };
            window.__faRaf = globalThis.__faRaf;

            globalThis.__faStatus = function () {
              return { hidden: document.hidden, readyState: document.readyState, title: document.title || '', suspended: __faSuspended, intervals: globalThis.__faIntervals.length };
            };
            window.__faStatus = globalThis.__faStatus;
            globalThis.__faSuspend = function () {
              __faSuspended = true;
              for (var i = 0; i < globalThis.__faIntervals.length; i++) { try { clearInterval(globalThis.__faIntervals[i]); } catch (_) {} }
              globalThis.__faIntervals = [];
              try { document.body && document.body.classList.add('fa-suspended'); } catch (_) {}
            };
            window.__faSuspend = globalThis.__faSuspend;
            globalThis.__faResume = function () {
              __faSuspended = false;
              try { document.body && document.body.classList.remove('fa-suspended'); } catch (_) {}
            };
            window.__faResume = globalThis.__faResume;

            var head = document.head || document.documentElement;
            var st = document.createElement('style');
            st.id = 'fa-native-css';
            st.textContent = \(css);
            head.appendChild(st);
            var m = document.querySelector('meta[name="viewport"]');
            if (!m) { m = document.createElement('meta'); m.name = 'viewport'; head.appendChild(m); }
            m.setAttribute('content', 'width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover');

            if (!window.__faErrHooked) {
              window.__faErrHooked = true;
              function __faPostErr(d) {
                try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'error', message: d.message, detail: d }); } catch (_) {}
              }
              function __faReason(r) {
                var o = { message: '', name: '', stack: '' };
                if (r == null) return o;
                if (r instanceof Error) { o.message = String(r.message || ''); o.name = String(r.name || ''); o.stack = String(r.stack || ''); }
                else if (typeof r === 'string') { o.message = r; }
                else { try { o.message = JSON.stringify(r); } catch (_) { o.message = String(r); } }
                return o;
              }
              function __faCollect(ev) {
                var e = ev.error || {};
                var t = ev.target || {};
                var tinfo = t.tagName ? String(t.tagName) : '';
                if (t.src) tinfo += ' src=' + String(t.src).slice(0, 140);
                if (t.href) tinfo += ' href=' + String(t.href).slice(0, 140);
                return { target: tinfo,
                  filename: String(ev.filename || e.fileName || ''),
                  line: ev.lineno || e.lineNumber || 0, col: ev.colno || e.columnNumber || 0,
                  name: String(e.name || ''), stack: String(e.stack || '') };
              }
              window.addEventListener('error', function (ev) {
                var c = __faCollect(ev);
                __faPostErr({ source: 'error',
                  message: String(ev.message || (ev.error && ev.error.message) || 'error'),
                  name: c.name, target: c.target, filename: c.filename,
                  line: c.line, col: c.col, stack: c.stack });
              });
              window.addEventListener('unhandledrejection', function (ev) {
                var i = __faReason(ev.reason);
                __faPostErr({ source: 'rejection', message: i.message || '未捕获的 Promise 拒绝', name: i.name, target: '', filename: '', line: 0, col: 0, stack: i.stack });
              });
              window.onerror = function (msg, src, line, col, err) {
                var e = err || {};
                __faPostErr({ source: 'onerror', message: String(msg || e.message || 'error'),
                  name: String(e.name || ''), target: '', filename: String(src || ''),
                  line: line || 0, col: col || 0, stack: String(e.stack || '') });
              };
              ['error', 'warn'].forEach(function (k) {
                var orig = console[k];
                console[k] = function () {
                  try {
                    var parts = Array.prototype.map.call(arguments, function (a) {
                      return (a instanceof Error) ? (a.name + ': ' + a.message + (a.stack ? ' | ' + a.stack : '')) : String(a);
                    });
                    __faPostErr({ source: 'console-' + k, message: parts.slice(0, 6).join(' '), name: '', target: '', filename: '', line: 0, col: 0, stack: '' });
                  } catch (_) {}
                  if (orig) orig.apply(console, arguments);
                };
              });
            }

            __faDiag({ boot: 'ready', raf: typeof window.requestAnimationFrame, faRaf: typeof globalThis.__faRaf, perf: typeof globalThis.__faPerf });
          } catch (sb) { try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'error', message: 'startJS: ' + (sb && sb.message), detail: { source: 'startJS', name: (sb && sb.name) || '', stack: (sb && sb.stack) || '', target: '', filename: '', line: 0, col: 0 } }); } catch (_) {} }
        })();
        """
    }

    /// 文档结束再追加一份打底 CSS，压过 FA 自带默认皮肤；并锁 viewport、输入框 16px。
    static var endScript: String {
        let css = cssTemplate(baseCSS + sideGlassCSS)
        return """
        (function(){
          try {
            var old = document.getElementById('fa-native-css-end');
            if (old) old.remove();
            var st = document.createElement('style');
            st.id = 'fa-native-css-end';
            st.textContent = \(css);
            (document.head || document.documentElement).appendChild(st);
            var m = document.querySelector('meta[name="viewport"]');
            if (!m) { m = document.createElement('meta'); m.name = 'viewport'; (document.head || document.documentElement).appendChild(m); }
            m.setAttribute('content', 'width=device-width,initial-scale=1,maximum-scale=1,minimum-scale=1,user-scalable=no,viewport-fit=cover');
            var fixInputs = function () {
              document.querySelectorAll('input,select,textarea').forEach(function (el) { el.style.fontSize = '16px'; });
            };
            fixInputs();
            try {
              var mo = new MutationObserver(fixInputs);
              mo.observe(document.documentElement, { childList: true, subtree: true });
            } catch (e) {}

            // 卡片点击改为回原生唤起阅读器，而不是打开前端内部详情弹窗。
            try {
              window.showWork = function (id) {
                try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'open', id: String(id) }); } catch (_) {}
              };
            } catch (e) {}

            // marksSync 收集器：前端编辑保存后由 persistWorkPatch 调用，回传全部作品元数据/标记。
            globalThis.__faPostMarks = function () {
              try {
                var out = (typeof state !== 'undefined' && state && state.works) ? state.works : [];
                var payload = out.map(function (w) {
                  var v = (w.versions && w.versions[0]) || {};
                  return {
                    id: w.id,
                    title: v.title || '',
                    authors: (v.authors || []).slice(),
                    relationships: (v.relationships || []).slice(),
                    fandoms: (v.fandoms || []).slice(),
                    characters: (v.characters || []).slice(),
                    tags: (v.tags || []).slice(),
                    warnings: (v.warnings || []).slice(),
                    category: (v.category || []).slice(),
                    summary: v.summary || '',
                    rating: v.rating || '',
                    status: v.complete === true ? '完结' : '连载',
                    customTags: (w.customTags || []).slice(),
                    note: w.note || '',
                    favorite: !!w.favorite,
                    loved: !!w.loved,
                    reread: !!w.reread,
                    hidden: !!w.hidden,
                    ending: w.ending || ''
                  };
                });
                window.webkit.messageHandlers.faBridge.postMessage({ action: 'marksSync', works: payload });
              } catch (_) {}
            };
            window.__faPostMarks = globalThis.__faPostMarks;
          } catch (sb) { try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'error', message: 'endJS: ' + (sb && sb.message), detail: { source: 'endJS', name: (sb && sb.name) || '', stack: (sb && sb.stack) || '', target: '', filename: '', line: 0, col: 0 } }); } catch (_) {} }
        })();
        """
    }
}
