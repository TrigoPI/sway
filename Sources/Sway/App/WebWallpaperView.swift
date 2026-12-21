import AppKit
import WebKit

/// A web page shown as the wallpaper (a web theme), with a bridge that hands
/// it what the native themes react to: the icon areas, the mouse and whether
/// the desktop is visible. The window ignores the mouse, so the page gets no
/// events of its own.
///
/// Prototype (#43): set `SWAY_WEB_THEME=/path/to/index.html`.
final class WebWallpaperView: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    /// The page to show instead of the theme, from `SWAY_WEB_THEME`.
    static let pageURL: URL? = ProcessInfo.processInfo.environment["SWAY_WEB_THEME"]
        .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }

    private let webView: WKWebView
    private let screenFrame: CGRect
    private var mouseMonitors: [Any] = []
    private var lastPointer: CGPoint??
    private var pointerPending = false
    /// What was last sent, sent again when the page (re)loads.
    private var sent: [String: String] = [:]

    init(screen: NSScreen, page: URL) {
        screenFrame = screen.frame
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: Self.bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        configuration.userContentController = controller
        webView = WKWebView(frame: NSRect(origin: .zero, size: screen.frame.size), configuration: configuration)
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))

        controller.add(WeakHandler(self), name: "sway")
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        addSubview(webView)

        // A theme only reads its own folder and never reaches the network.
        // Content rule regexes take no disjunctions: one rule per scheme.
        let blockNetwork = "[" + ["https?", "wss?"].map {
            #"{"trigger":{"url-filter":"^\#($0)://"},"action":{"type":"block"}}"#
        }.joined(separator: ",") + "]"
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "sway.web-theme.offline", encodedContentRuleList: blockNetwork
        ) { [weak self] list, error in
            guard let self else { return }
            if let list {
                controller.add(list)
            } else {
                NSLog("Sway: web theme network block failed: \(String(describing: error))")
            }
            webView.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }

        // Global monitors see the mouse over other apps; local ones over our menu.
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.pointerMoved() }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handler($0); return $0 }) {
            mouseMonitors.append(local)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        mouseMonitors.forEach(NSEvent.removeMonitor)
    }

    // MARK: - To the page

    /// Icon areas in this screen's coordinates (origin bottom-left), handed to
    /// the page in its own (CSS points, origin top-left).
    func setIcons(_ rects: [CGRect]) {
        let height = screenFrame.height
        let list = rects.map {
            #"{"x":\#(Int($0.minX)),"y":\#(Int(height - $0.maxY)),"w":\#(Int($0.width)),"h":\#(Int($0.height))}"#
        }
        emit("icons", "[\(list.joined(separator: ","))]")
    }

    func setVisible(_ visible: Bool) {
        emit("visibility", visible ? "true" : "false")
    }

    /// Sends the mouse once per run loop turn at most, however many events came.
    private func pointerMoved() {
        guard !pointerPending else { return }
        pointerPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            pointerPending = false
            let global = NSEvent.mouseLocation
            let pointer: CGPoint? = screenFrame.contains(global)
                ? CGPoint(x: global.x - screenFrame.minX, y: screenFrame.maxY - global.y)
                : nil
            guard lastPointer != .some(pointer) else { return }
            lastPointer = .some(pointer)
            emit("pointer", pointer.map { #"{"x":\#($0.x),"y":\#($0.y)}"# } ?? "null")
        }
    }

    private func emit(_ event: String, _ json: String) {
        sent[event] = json
        webView.evaluateJavaScript("window.sway && sway._emit('\(event)', \(json))")
    }

    // MARK: - Navigation

    /// The page's process can end (memory pressure, a crash): load it again,
    /// or the wallpaper stays blank.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        NSLog("Sway: web theme process ended, reloading")
        webView.reload()
    }

    // MARK: - From the page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if body["ready"] != nil {
            sent.forEach { emit($0.key, $0.value) }
        }
        if let error = body["error"] {
            NSLog("Sway: web theme error: \(error)")
        }
        if let fps = body["fps"] {
            NSLog("Sway: web theme \(fps) fps")
        }
    }

    /// The page's API, defined before any of its scripts run.
    private static let bridge = """
    (() => {
      const handlers = {};
      const last = {};
      const post = m => window.webkit.messageHandlers.sway.postMessage(m);
      queueMicrotask(() => post({ ready: true }));
      addEventListener('error', e => post({ error: `${e.message} (${e.filename}:${e.lineno})` }));
      window.sway = {
        on(event, fn) {
          (handlers[event] ||= []).push(fn);
          if (event in last) fn(last[event]);
        },
        _emit(event, value) {
          last[event] = value;
          (handlers[event] || []).forEach(fn => fn(value));
        },
        // draw(dt, t) returns whether something moves fast: then it runs on
        // every display frame, else at idleFps.
        loop(draw, { idleFps = 20 } = {}) {
          let previous = performance.now(), frames = 0, since = previous, timer = null;
          let visible = true;
          const step = now => {
            timer = null;
            const dt = Math.min((now - previous) / 1000, 0.1);
            previous = now;
            frames++;
            if (now - since >= 5000) {
              post({ fps: Math.round(frames * 10000 / (now - since)) / 10 });
              frames = 0; since = now;
            }
            const active = draw(dt, now / 1000);
            schedule(active);
          };
          const schedule = active => {
            if (!visible) return;
            if (active) requestAnimationFrame(step);
            else timer = setTimeout(() => requestAnimationFrame(step), 1000 / idleFps);
          };
          sway.on('visibility', v => {
            const wasVisible = visible;
            visible = v;
            if (v && !wasVisible) { previous = performance.now(); schedule(true); }
          });
          // Any move of the mouse wakes the loop at once.
          sway.on('pointer', () => {
            if (timer !== null) { clearTimeout(timer); timer = null; requestAnimationFrame(step); }
          });
          requestAnimationFrame(step);
        },
      };
    })();
    """
}

/// WKUserContentController keeps its handlers strongly; this breaks the cycle.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
