import AppKit
import QuartzCore

/// Drives the frame loop: the view's display link on macOS 14+, a timer on
/// Ventura (which has no NSView display link).
@MainActor
final class FrameClock {
    private let onFrame: (FrameClock) -> Void
    private var link: AnyObject?
    private var timer: Timer?
    private var fps: Double = 60
    private(set) var timestamp: CFTimeInterval = 0

    init(view: NSView, onFrame: @escaping (FrameClock) -> Void) {
        self.onFrame = onFrame
        // BIRKIN_TIMER_CLOCK=1 forces the Ventura path, for testing on newer macOS.
        if #available(macOS 14, *), ProcessInfo.processInfo.environment["BIRKIN_TIMER_CLOCK"] == nil {
            let l = view.displayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            startTimer()
        }
    }

    var isPaused: Bool {
        get {
            if #available(macOS 14, *), let l = link as? CADisplayLink { return l.isPaused }
            return timer == nil
        }
        set {
            if #available(macOS 14, *), let l = link as? CADisplayLink {
                l.isPaused = newValue
            } else if newValue {
                timer?.invalidate()
                timer = nil
            } else if timer == nil {
                startTimer()
            }
        }
    }

    /// Stops for good. The display link holds on to its target until this.
    func invalidate() {
        if #available(macOS 14, *), let l = link as? CADisplayLink { l.invalidate() }
        link = nil
        timer?.invalidate()
        timer = nil
    }

    /// Frames per second to aim for (busy 60, idle floating 24).
    func setRate(minimum: Float, preferred: Float) {
        if #available(macOS 14, *), let l = link as? CADisplayLink {
            l.preferredFrameRateRange = CAFrameRateRange(minimum: minimum, maximum: preferred, preferred: preferred)
        } else if Double(preferred) != fps {
            fps = Double(preferred)
            if timer != nil { timer?.invalidate(); startTimer() }
        }
    }

    private func startTimer() {
        let t = Timer(timeInterval: 1 / fps, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timestamp = CACurrentMediaTime()
                self.onFrame(self)
            }
        }
        t.tolerance = 0.002
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @available(macOS 14, *)
    @objc private func tick(_ link: CADisplayLink) {
        timestamp = link.timestamp
        onFrame(self)
    }
}
