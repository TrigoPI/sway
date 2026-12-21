import AppKit
import SwayEngine
import WebKit

/// A web page shown as the wallpaper (a web theme), with a bridge that hands
/// it what the native themes react to: the icon areas, the mouse, the sun and
/// whether the desktop is visible. The window ignores the mouse, so the page
/// gets no events of its own. `THEMES.md` documents the bridge for authors.
final class WebWallpaperView: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    enum Tuning {
        /// The mouse goes to the page at most this often, however many events come.
        static let pointerInterval: TimeInterval = 1.0 / 60
        /// How often the sun is sent again: it moves a degree in four minutes.
        static let sunInterval: TimeInterval = 30
    }

    /// `SWAY_WEB_THEME=/path/to/index.html` shows that page whatever the menu
    /// says, to try a theme from anywhere.
    static let pageOverride: URL? = ProcessInfo.processInfo.environment["SWAY_WEB_THEME"]
        .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }

    /// `SWAY_WEB_FPS=1` logs each page's frame rate every 5 s, to tune a theme.
    private static let logsFrameRate = ProcessInfo.processInfo.environment["SWAY_WEB_FPS"] == "1"

    private let webView: WKWebView
    private let screenFrame: CGRect
    private var clock: SunClock
    private var mouseMonitors: [Any] = []
    private var lastPointer: CGPoint??
    private var pointerPending = false
    private var pointerSentAt: TimeInterval = 0
    private var sunTimer: Timer?
    /// What was last sent, sent again when the page (re)loads.
    private var sent: [String: String] = [:]

    /// - Parameters:
    ///   - page: the theme's `index.html`; only its folder is readable.
    ///   - clock: where the sun is worked out for.
    init(screen: NSScreen, page: URL, clock: SunClock) {
        screenFrame = screen.frame
        self.clock = clock
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: "const __swayLogFps = \(Self.logsFrameRate);\n" + Self.bridge,
            injectionTime: .atDocumentStart, forMainFrameOnly: true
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

        sendSun()
        let timer = Timer(timeInterval: Tuning.sunInterval, repeats: true) { [weak self] _ in self?.sendSun() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        sunTimer = timer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        mouseMonitors.forEach(NSEvent.removeMonitor)
        sunTimer?.invalidate()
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

    /// A picture of the page as it is now (the Sway window's previews).
    func snapshot(_ done: @escaping (NSImage?) -> Void) {
        webView.takeSnapshot(with: nil) { image, _ in done(image) }
    }

    /// The sun's elevation in degrees, how far through the day or the night,
    /// whether it is rising, and the moon's phase (0 new, 0.5 full).
    private func sendSun() {
        let now = clock.now()
        let sun = clock.sun(at: now)
        func number(_ value: Double?) -> String {
            value.map { String(format: "%.4f", $0) } ?? "null"
        }
        emit("sun", #"{"elevation":\#(number(sun.elevation)),"day":\#(number(sun.dayProgress)),"night":\#(number(sun.nightProgress)),"rising":\#(sun.isRising),"moon":\#(number(SunClock.moonPhase(at: now)))}"#)
    }

    func setSunCoordinate(_ coordinate: SunClock.Coordinate?) {
        guard coordinate != clock.coordinate else { return }
        clock.coordinate = coordinate
        sendSun()
    }

    /// Follows the mouse, once the page listens to it: sending it to a page
    /// that ignores it (a still picture) would cost several points of CPU
    /// while it moves. Global monitors see the mouse over other apps; local
    /// ones over Sway's menu.
    private func followMouse() {
        guard mouseMonitors.isEmpty else { return }
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.pointerMoved() }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handler($0); return $0 }) {
            mouseMonitors.append(local)
        }
        pointerMoved()
    }

    /// Sends the mouse at most every `Tuning.pointerInterval`, however many
    /// events came: each send wakes the page's process.
    private func pointerMoved() {
        guard !pointerPending else { return }
        pointerPending = true
        let wait = max(0, pointerSentAt + Tuning.pointerInterval - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            pointerPending = false
            pointerSentAt = CACurrentMediaTime()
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
        if body["wants"] as? String == "pointer" {
            followMouse()
        }
        if let error = body["error"] {
            NSLog("Sway: web theme error: \(error)")
        }
        if let fps = body["fps"] {
            NSLog("Sway: web theme \(webView.url?.deletingLastPathComponent().lastPathComponent ?? "") \(fps) fps")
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
          if (event === 'pointer' && !handlers.pointer) post({ wants: 'pointer' });
          (handlers[event] ||= []).push(fn);
          if (event in last) fn(last[event]);
        },
        _emit(event, value) {
          last[event] = value;
          (handlers[event] || []).forEach(fn => fn(value));
        },
        // draw(dt, t) returns whether something moves fast: then it runs at
        // activeFps (on display frames), else at idleFps. Moving the mouse
        // wakes it at once; it stops while the desktop is hidden.
        loop(draw, { idleFps = 20, activeFps = 30 } = {}) {
          const activeGap = 1000 / Math.max(1, activeFps);
          const idleGap = 1000 / Math.max(1, idleFps);
          let previous = performance.now(), frames = 0, since = previous;
          let active = true, visible = true, scheduled = false, timer = null;
          const tick = now => {
            scheduled = false;
            if (!visible) return;
            // Display frames come faster than activeFps: skip until a frame's
            // gap has passed (a few ms early is fine).
            if (active && now - previous < activeGap - 4) { schedule(); return; }
            const dt = Math.min((now - previous) / 1000, 0.1);
            previous = now;
            if (__swayLogFps && ++frames && now - since >= 5000) {
              post({ fps: Math.round(frames * 10000 / (now - since)) / 10 });
              frames = 0; since = now;
            }
            active = !!draw(dt, now / 1000);
            schedule();
          };
          const schedule = () => {
            if (scheduled || !visible) return;
            scheduled = true;
            if (active) requestAnimationFrame(tick);
            else timer = setTimeout(() => { timer = null; requestAnimationFrame(tick); }, idleGap);
          };
          const wake = () => {
            active = true;
            if (timer !== null) { clearTimeout(timer); timer = null; scheduled = false; schedule(); }
          };
          sway.on('visibility', v => {
            if (v === visible) return;
            visible = v;
            if (v) { previous = performance.now(); active = true; schedule(); }
            else if (timer !== null) { clearTimeout(timer); timer = null; scheduled = false; }
          });
          sway.on('pointer', wake);
          schedule();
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
