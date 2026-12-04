import Foundation
import Darwin
import Metal

/// Will a local model fit in this Mac's memory, and with which context window?
///
/// Measured on a 32 GB M-series Mac with Ollama 0.40.17 (MLX runner, see docs/roundtable/FIX_PROGRESS.md): loading a
/// model grew wired memory by its file size plus 0.6 to 1.3 GiB at num_ctx 8,192, and `/api/ps` reported the requested
/// context, so MLX honours num_ctx at load. The hard limit is what Metal lets one process keep resident
/// (`recommendedMaxWorkingSetSize`, about 78% of RAM there), capped at RAM minus a reserve for macOS. A model under the
/// limit but over what is free right now still loads: macOS compresses or pages other apps first (the 35b load moved
/// about 6 GiB to swap). That case is a warning, not a block.
public struct LocalMemoryFit: Equatable, Sendable {
    public static let gib: UInt64 = 1 << 30
    /// Runner, buffers and the context cache at 8,192 tokens (measured at most 1.3 GiB, rounded up).
    public static let overhead8K: UInt64 = 3 * gib / 2
    /// Each further 8,192 tokens of context.
    public static let overheadPer8K: UInt64 = gib
    /// Left for macOS and the app itself.
    public static let systemReserve: UInt64 = 6 * gib
    /// Extra room required before two models may stay resident together.
    public static let shareMargin: UInt64 = 2 * gib

    public let totalBytes: UInt64
    public let modelLimitBytes: UInt64
    public let freeNowBytes: UInt64

    public init(totalBytes: UInt64, workingSetBytes: UInt64?, freeNowBytes: UInt64) {
        self.totalBytes = totalBytes
        let reserveCap = totalBytes > Self.systemReserve ? totalBytes - Self.systemReserve : 0
        let metal = workingSetBytes.flatMap { $0 > 0 ? $0 : nil } ?? totalBytes / 3 * 2
        modelLimitBytes = min(metal, reserveCap)
        self.freeNowBytes = freeNowBytes
    }

    /// This Mac now. Never fails: unknown values fall back to conservative ones.
    public static func current() -> LocalMemoryFit {
        LocalMemoryFit(totalBytes: ProcessInfo.processInfo.physicalMemory,
                       workingSetBytes: MTLCreateSystemDefaultDevice().map { $0.recommendedMaxWorkingSetSize },
                       freeNowBytes: freeNowBytes() ?? 0)
    }

    /// Pages macOS can hand out without compressing or paging anything: free, inactive, speculative and purgeable.
    public static func freeNowBytes() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return nil }
        var page: vm_size_t = 0
        guard host_page_size(mach_host_self(), &page) == KERN_SUCCESS else { return nil }
        let pages = UInt64(stats.free_count) + UInt64(stats.inactive_count) + UInt64(stats.speculative_count) + UInt64(stats.purgeable_count)
        return pages * UInt64(page)
    }

    /// Memory one model needs at a context window. Saturates instead of overflowing.
    public static func needBytes(weights: Int64, context: Int) -> UInt64 {
        let steps = UInt64(max(0, (max(context, 8_192) - 1) / 8_192))
        let (a, o1) = UInt64(max(0, weights)).addingReportingOverflow(overhead8K)
        let (b, o2) = a.addingReportingOverflow(steps * overheadPer8K)
        return o1 || o2 ? .max : b
    }

    public enum Verdict: Equatable, Sendable {
        /// Fits with room to spare right now.
        case fits(context: Int, need: UInt64)
        /// Fits under the limit, but more than is free now: macOS will push other apps to disk while it loads.
        case tight(context: Int, need: UInt64)
        /// Larger than this Mac lets a model hold. Never seated.
        case tooLarge(need: UInt64)

        public var context: Int? {
            switch self { case .fits(let c, _), .tight(let c, _): return c; case .tooLarge: return nil }
        }
        public var need: UInt64 {
            switch self { case .fits(_, let n), .tight(_, let n), .tooLarge(let n): return n }
        }
    }

    /// 16,384 tokens when that fits under the limit, else 8,192, else too large. `alreadyResident` means the weights are
    /// loaded, so nothing new has to be found free.
    public func verdict(weights: Int64, alreadyResident: Bool = false) -> Verdict {
        for context in [16_384, 8_192] {
            let need = Self.needBytes(weights: weights, context: context)
            guard need <= modelLimitBytes else { continue }
            return alreadyResident || need <= freeNowBytes ? .fits(context: context, need: need) : .tight(context: context, need: need)
        }
        return .tooLarge(need: Self.needBytes(weights: weights, context: 8_192))
    }

    /// True when all these models can stay resident together at 8,192 tokens with a margin.
    public func canShare(_ weights: [Int64]) -> Bool {
        var total = Self.shareMargin
        for w in weights {
            let (sum, overflow) = total.addingReportingOverflow(Self.needBytes(weights: w, context: 8_192))
            if overflow { return false }
            total = sum
        }
        return total <= modelLimitBytes
    }

    /// "21 GB", rounded up to whole decimal gigabytes as Finder shows them.
    public static func gigabytes(_ bytes: UInt64) -> String {
        "\((bytes + 999_999_999) / 1_000_000_000) GB"
    }

    /// One plain sentence for the seat picker, or nil when the model simply fits.
    public func note(model: String, weights: Int64) -> String? {
        switch verdict(weights: weights) {
        case .fits: return nil
        case .tight(_, let need):
            return "Needs ~\(Self.gigabytes(need)); about \(Self.gigabytes(freeNowBytes)) is free now, so macOS will move other apps to disk while it loads."
        case .tooLarge(let need):
            return "Needs ~\(Self.gigabytes(need)); this Mac can give a model at most ~\(Self.gigabytes(modelLimitBytes))."
        }
    }
}
