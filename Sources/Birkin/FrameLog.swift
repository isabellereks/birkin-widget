import AppKit
import SceneKit

/// Development aid: `BIRKIN_FRAMELOG=1` prints frame-time spikes from the
/// live app, with what happened that frame, on both the main thread (the
/// frame loop) and SceneKit's render thread (where shader compiles and
/// buffer uploads land).
@MainActor
final class FrameLog {
    static func make() -> FrameLog? {
        ProcessInfo.processInfo.environment["BIRKIN_FRAMELOG"] != nil ? FrameLog() : nil
    }

    private var timer: Timer?
    private var lastFrames = 0

    init() {
        // Ticks and renders per second, every 5 s.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let ticks = self.frames - self.lastFrames
                self.lastFrames = self.frames
                flushPrint(String(format: "[rate] ticks %.1f/s, renders %.1f/s", Double(ticks) / 5, self.render.takeRate(over: 5)))
            }
        }
    }

    private var notes: [String] = []
    private var lastTick: CFTimeInterval = 0
    private var prevBusy = false
    private(set) var spikes = 0
    private(set) var frames = 0
    private(set) var worstGap: Double = 0
    private(set) var worstWork: Double = 0
    let render = RenderTimer()

    /// Notes a piece of work done this frame and how long it took.
    func measure(_ what: String, since start: CFTimeInterval) {
        let ms = (CACurrentMediaTime() - start) * 1000
        if ms >= 1 { notes.append("\(what) \(String(format: "%.1f", ms))ms") }
    }

    func note(_ what: String) { notes.append(what) }

    /// Called at the end of each tick. Logs work over 8 ms, or a gap since
    /// the last tick over 22 ms while the loop was meant to run at 60 fps.
    func endTick(start: CFTimeInterval, busy: Bool) {
        let end = CACurrentMediaTime()
        let work = (end - start) * 1000
        let gap = lastTick == 0 ? 0 : (start - lastTick) * 1000
        lastTick = end
        frames += 1
        worstWork = max(worstWork, work)
        // Only between two full-rate frames: the slow float and pauses
        // are meant to be slow.
        let bothBusy = busy && prevBusy
        prevBusy = busy
        if bothBusy { worstGap = max(worstGap, gap) }
        if work > 8 || (bothBusy && gap > 22) {
            spikes += 1
            let what = notes.isEmpty ? "" : " · " + notes.joined(separator: ", ")
            flushPrint(String(format: "[frame] gap %5.1fms work %5.1fms", gap, work) + what)
        }
        notes.removeAll()
    }

    func summary() {
        flushPrint(String(format: "[frame] %d ticks, %d spikes, worst gap %.1fms, worst tick %.1fms", frames, spikes, worstGap, worstWork))
        render.summary()
    }
}

/// Times SceneKit's render thread: each frame's encode, and gaps between frames.
final class RenderTimer: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var started: CFTimeInterval = 0
    private var lastEnd: CFTimeInterval = 0
    private var frames = 0
    private var slow = 0
    private var worst: Double = 0

    func renderer(_ renderer: any SCNSceneRenderer, willRenderScene scene: SCNScene, atTime time: TimeInterval) {
        lock.lock(); started = CACurrentMediaTime(); lock.unlock()
    }

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        let end = CACurrentMediaTime()
        lock.lock()
        let ms = (end - started) * 1000
        let gap = lastEnd == 0 ? 0 : (end - lastEnd) * 1000
        lastEnd = end
        frames += 1
        worst = max(worst, ms)
        if ms > 8 { slow += 1 }
        lock.unlock()
        if ms > 8 {
            flushPrint(String(format: "[render] encode %5.1fms (since last frame %5.1fms)", ms, gap))
        }
    }

    func summary() {
        lock.lock(); defer { lock.unlock() }
        flushPrint(String(format: "[render] %d frames, %d over 8ms, worst %.1fms", frames, slow, worst))
    }

    private var counted = 0
    func takeRate(over seconds: Double) -> Double {
        lock.lock(); defer { lock.unlock() }
        let n = frames - counted
        counted = frames
        return Double(n) / seconds
    }
}

/// Prints and flushes at once, so logs survive the app being killed.
func flushPrint(_ line: String) {
    print(line)
    fflush(stdout)
}
