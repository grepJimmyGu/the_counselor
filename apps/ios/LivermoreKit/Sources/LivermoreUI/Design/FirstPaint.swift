import Foundation
#if DEBUG && canImport(Darwin)
import Darwin
#endif

/// Debug builds only: with `-measureFirstPaint`, prints once how long after
/// the process started Today first drew the user's stocks with their prices
/// (Slice L, L4: "loading no slower"). Release builds print nothing.
enum FirstPaint {
    @MainActor private static var done: Set<String> = []

    @MainActor static func mark(_ what: String) {
        #if DEBUG && canImport(Darwin)
        guard ProcessInfo.processInfo.arguments.contains("-measureFirstPaint"), done.insert(what).inserted else { return }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return }
        let start = info.kp_proc.p_un.__p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        let ms = (Date().timeIntervalSince1970 - started) * 1000
        print("FIRST_PAINT \(what) \(Int(ms.rounded())) ms")
        #endif
    }
}
