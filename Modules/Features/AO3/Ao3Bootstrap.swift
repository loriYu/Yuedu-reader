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
    .fa-progress-row{font-size:12px;color:var(--muted,#77776f);margin-bottom:3px;text-align:center}
    .fa-progress-track{height:5px;border-radius:3px;background:var(--line,#e9e4da);overflow:hidden}
    .fa-progress-fill{height:5px;border-radius:3px;background:var(--accent,#657b70)}
    .fa-meta{font-size:12px;color:var(--muted,#77776f);margin:2px 0 4px;text-align:center}
    .fa-del{color:#b3403a;border:0;background:none;font-size:13px;padding:4px 8px;cursor:pointer}
    .fa-deliver{color:#3f6f5f;border:0;background:none;font-size:13px;padding:4px 8px;cursor:pointer}
    .workfooter [data-read-native]{background:transparent;color:var(--accent,#657b70);border:0;font-size:13px;padding:4px 8px;cursor:pointer}
    .fa-progress-row span{font-size:12px;color:var(--muted,#77776f)}
    body{background:transparent !important;-webkit-text-size-adjust:100%;text-size-adjust:100%}
    .shell,main,#view{background:transparent !important}
    #view{padding-bottom:112px !important}
    body.dark{background:#202421 !important;color:#e8e8df !important}
    body.dark .shell,body.dark main,body.dark #view{background:#202421 !important}
    body.dark .side,body.dark header.top{background:#292e2a !important}
    body.dark .work{background:color-mix(in srgb,var(--paper) 70%,transparent)!important}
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
    static let sideGlassCSS = """
    .side{background-color:rgba(255,255,255,0.5) !important;-webkit-backdrop-filter:blur(12px);backdrop-filter:blur(12px);border:0 !important;box-shadow:none !important}
    .brandbar{background:transparent !important}
    body.dark .side{background-color:rgba(32,32,32,0.65) !important}
    body.dark .brandbar{background:transparent !important}
    """

    /// 把 CSS 包成 JS 模板字符串字面量（反引号），兜底转义反引号/反斜杠/`${`。
    static func cssTemplate(_ s: String) -> String {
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

            // 探针：前端进入原生 confirm 前上报一次。若原生 confirm 委托未回调，
            // 日志会出现 "confirm-invoked" 但无原生 confirm 回调，即可定位断点在 WebKit 委托侧。
            if (!window.__faConfirmHooked) {
                window.__faConfirmHooked = true;
                var __faOrigConfirm = window.confirm.bind(window);
                window.confirm = function (msg) {
                    __faDiag({ boot: 'confirm-invoked', message: String(msg).slice(0, 60) });
                    return __faOrigConfirm(msg);
                };
            }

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

            // #312 卡片原生桥接：按钮(读原文/删除/投递)、进度条、精简 chip、点击委托。
            \(bridgeScript)
          } catch (sb) { try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'error', message: 'endJS: ' + (sb && sb.message), detail: { source: 'endJS', name: (sb && sb.name) || '', stack: (sb && sb.stack) || '', target: '', filename: '', line: 0, col: 0 } }); } catch (_) {} }
        })();
        """
    }

    /// 卡片桥接 JS：扫描卡片挂按钮、画进度条、点击回传 open/delete/deliver。
    /// 数据由原生 `injectWorks` 挂到 `window.__faProgress`（f=id, r=ratio, s=status, c=章, w=字）。
    private static var bridgeScript: String {
        """
        (function(){
          try {
            function diag(p){ try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'diag', message: JSON.stringify(p) }); } catch (_) {} }
            function cardFile(w){ var v=(w.versions||[])[0]||{}; return v.filename||v.path||''; }

            var invLabels = { '待核对':1, '尚无中文译本':1, '仅有中文版':1, '已翻译':1, '中文原作':1, '未翻译':1 };
            var statusLabels = { '未读':1, '想读':1, '在读':1, '已读':1, '弃文':1 };

            function decorateCard(art){
              var strip = art.querySelector('.length-strip');
              if (strip) {
                var main = strip.querySelector('.length-main');
                if (main) main.style.display = 'none';
                strip.querySelectorAll('span').forEach(function(sp){
                  var t = sp.textContent || '';
                  var idx = t.indexOf('：');
                  if (idx >= 0) sp.textContent = t.slice(idx + 1);
                });
                if (!(strip.textContent || '').replace(/\\s/g, '')) strip.style.display = 'none';
              }
              art.querySelectorAll('.a69-status .chip').forEach(function(ch){
                var t = (ch.textContent || '').trim();
                if (t.indexOf('原作：') === 0 || t.indexOf('可用：') === 0) { ch.style.display = 'none'; return; }
                if (t.indexOf('章') >= 0) { ch.style.display = 'none'; return; }
                if (invLabels[t] || statusLabels[t]) { ch.style.display = 'none'; return; }
              });
            }

            function ensureButtons(art){
              var id = art.getAttribute('data-a65-work') || '';
              var foot = art.querySelector('.workfooter');
              if (!foot) return;
              decorateCard(art);
              if (!art.querySelector('[data-read-native]')) {
                var b = document.createElement('button');
                b.setAttribute('data-read-native', '1'); b.setAttribute('data-fa-id', id);
                b.textContent = '读原文'; foot.prepend(b);
              }
              if (!art.querySelector('[data-del-native]')) {
                var d = document.createElement('button');
                d.setAttribute('data-del-native', '1'); d.setAttribute('data-fa-id', id);
                d.className = 'fa-del'; d.textContent = '删除'; foot.append(d);
              }
              if (!art.querySelector('[data-deliver-native]')) {
                var s = document.createElement('button');
                s.setAttribute('data-deliver-native', '1'); s.setAttribute('data-fa-id', id);
                s.className = 'fa-deliver'; s.textContent = '投递'; foot.append(s);
              }
            }

            window.__faRenderProgress = function(){
              var SKEL_SIG = 'skeleton';
              var SKEL_HTML = '<div class="fa-progress-row"><span>…</span></div>' +
                '<div class="fa-progress-track"><div class="fa-progress-fill" style="width:0%"></div></div>';
              var map = {};
              (window.__faProgress || []).forEach(function(p){ map[p.f] = p; });
              var works = (typeof state !== 'undefined' && state && state.works) || [];
              document.querySelectorAll('article.work').forEach(function(art){
                var id = art.getAttribute('data-a65-work') || '';
                var w = works.find(function(x){ return x.id === id; });
                var old = art.querySelector('.fa-progress');
                var oldMeta = art.querySelector('.fa-meta');
                if (!w) { if (old) old.remove(); if (oldMeta) oldMeta.remove(); return; }
                var p = map[w.id];

                if (!p) {
                  if (!oldMeta) {
                    oldMeta = document.createElement('div'); oldMeta.className = 'fa-meta';
                    var m0 = art.querySelector('.workfooter');
                    if (m0) m0.before(oldMeta); else art.appendChild(oldMeta);
                  }
                  if (oldMeta.dataset.sig !== SKEL_SIG) { oldMeta.dataset.sig = SKEL_SIG; oldMeta.textContent = '…'; }
                  if (!old) {
                    old = document.createElement('div'); old.className = 'fa-progress';
                    var f0 = art.querySelector('.workfooter');
                    if (f0) f0.before(old); else art.appendChild(old);
                  }
                  if (old.dataset.sig !== SKEL_SIG) { old.dataset.sig = SKEL_SIG; old.innerHTML = SKEL_HTML; }
                  return;
                }

                var metaParts = [];
                if (p.c > 0) metaParts.push(p.c + ' 章');
                if (p.w > 0) metaParts.push(p.w.toLocaleString() + ' 字');
                if (metaParts.length) {
                  if (!oldMeta) {
                    oldMeta = document.createElement('div'); oldMeta.className = 'fa-meta';
                    var mf = art.querySelector('.workfooter');
                    if (mf) mf.before(oldMeta); else art.appendChild(oldMeta);
                  }
                  var metaSig = metaParts.join(' · ');
                  if (oldMeta.dataset.sig !== metaSig) { oldMeta.dataset.sig = metaSig; oldMeta.textContent = metaSig; }
                } else if (oldMeta) { oldMeta.remove(); }

                if (!(p.r > 0.005)) {
                  if (!old) {
                    old = document.createElement('div'); old.className = 'fa-progress';
                    var f1 = art.querySelector('.workfooter');
                    if (f1) f1.before(old); else art.appendChild(old);
                  }
                  if (old.dataset.sig !== SKEL_SIG) { old.dataset.sig = SKEL_SIG; old.innerHTML = SKEL_HTML; }
                  return;
                }
                if (!old) {
                  old = document.createElement('div'); old.className = 'fa-progress';
                  var f2 = art.querySelector('.workfooter');
                  if (f2) f2.before(old); else art.appendChild(old);
                }
                var pct = Math.round(p.r * 100);
                var label = p.s === 'finished' ? '已读完' : (p.s === 'reading' ? '在读' : '未读');
                var sig = label + '|' + pct;
                if (old.dataset.sig !== sig) {
                  old.dataset.sig = sig;
                  old.innerHTML =
                    '<div class="fa-progress-row"><span>' + label + ' ' + pct + '%</span></div>' +
                    '<div class="fa-progress-track"><div class="fa-progress-fill" style="width:' +
                    (p.r * 100) + '%"></div></div>';
                }
              });
            };

            function scan(){
              ['fa-native-css', 'fa-native-css-end'].forEach(function(id){
                var s = document.getElementById(id);
                if (s && s.parentNode) document.head.appendChild(s);
              });
              var cards = 0;
              document.querySelectorAll('article.work').forEach(function(art){ cards++; ensureButtons(art); });
              window.__faRenderProgress && window.__faRenderProgress();
              diag({ scan: 'cards', cards: cards, progress: document.querySelectorAll('.fa-progress').length,
                     buttons: document.querySelectorAll('[data-read-native]').length });
            }

            var raf = 0;
            function schedule(){ cancelAnimationFrame(raf); raf = requestAnimationFrame(scan); }
            var host = document.getElementById('view') || document.body;
            var obs = new MutationObserver(schedule);
            obs.observe(host, { childList: true, subtree: true });
            scan();

            document.addEventListener('click', function(e){
              var openBtn = e.target.closest('[data-read-native]');
              var delBtn = e.target.closest('[data-del-native]');
              var deliverBtn = e.target.closest('[data-deliver-native]');
              var titleEl = e.target.closest('.workhead h3, .workhead h2, .workhead .title');
              var art = e.target.closest('article.work');
              var titleClick = !openBtn && !delBtn && !deliverBtn && titleEl && art;
              if (!openBtn && !delBtn && !deliverBtn && !titleClick) return;
              e.preventDefault(); e.stopPropagation();
              var id = (openBtn || delBtn || deliverBtn)
                ? (openBtn || delBtn || deliverBtn).getAttribute('data-fa-id')
                : (art ? art.getAttribute('data-a65-work') : '');
              var arr = (typeof state !== 'undefined' && state.works) || [];
              var w = arr.find(function(x){ return x.id === id; });
              if (!w) return;
              var action = deliverBtn ? 'deliver' : ((openBtn || titleClick) ? 'open' : 'delete');
              diag({ click: action, id: id });
              window.webkit.messageHandlers.faBridge.postMessage({
                action: action, id: id, file: cardFile(w), title: ((w.versions||[])[0]||{}).title || ''
              });
            }, true);
          } catch (nb) {
            try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'error', message: 'bridge: ' + (nb && nb.message), detail: { source: 'bridge', name: (nb && nb.name) || '', stack: (nb && nb.stack) || '', target: '', filename: '', line: 0, col: 0 } }); } catch (_) {}
          }
        })();
        """
    }
}
