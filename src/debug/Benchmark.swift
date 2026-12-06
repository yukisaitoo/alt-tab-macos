#if DEBUG
import Foundation

final class BenchmarkRunner {
    private static let startupDelay = 5000
    private static let showDuration = 500
    private static let hideDuration = 500
    private static var remainingCycles = 0

    static func startIfNeeded() {
        guard let mode = BenchmarkMode.parse(CommandLine.arguments) else { return }
        switch mode {
        case .showUi(let count):
            remainingCycles = count
            scheduleShow(after: startupDelay)
        case .snapshot(let directory):
            UiSnapshots.start(directory)
        }
    }

    private static func scheduleShow(after delay: Int) {
        guard remainingCycles > 0 else { scheduleTerminate(after: hideDuration); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) {
            Switcher.showUi()
            scheduleHide(after: showDuration)
        }
    }

    private static func scheduleHide(after delay: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) {
            Switcher.hideUi()
            remainingCycles -= 1
            scheduleShow(after: hideDuration)
        }
    }

    private static func scheduleTerminate(after delay: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) {
            App.shared.terminate(nil)
        }
    }
}

enum BenchmarkMode {
    case showUi(Int)
    case snapshot(String)

    static func parse(_ args: [String]) -> BenchmarkMode? {
        guard let index = args.firstIndex(of: "--benchmark"), index + 1 < args.count else { return nil }
        let mode = args[index + 1]
        if mode == "showUi" { return parseShowUi(args, index) }
        if mode == "snapshot" { return parseSnapshot(args, index) }
        Logger.error { "Unsupported benchmark mode: \(mode)" }
        return nil
    }

    private static func parseShowUi(_ args: [String], _ index: Int) -> BenchmarkMode? {
        guard index + 2 < args.count, let count = Int(args[index + 2]), count > 0 else {
            Logger.error { "Invalid benchmark showUi count" }
            return nil
        }
        return .showUi(count)
    }

    private static func parseSnapshot(_ args: [String], _ index: Int) -> BenchmarkMode? {
        guard index + 2 < args.count else {
            Logger.error { "benchmark snapshot needs an output directory" }
            return nil
        }
        return .snapshot(args[index + 2])
    }
}
#endif
