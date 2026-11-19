import CAtomic

/// 單一生產者（解碼執行緒）／單一消費者（render thread）的 Float ring buffer。
/// 讀寫位置是單調遞增的樣本計數，取餘數得到實際索引；不配置記憶體、不上鎖。
final class FloatRingBuffer: @unchecked Sendable {
    let capacity: Int
    private let storage: UnsafeMutablePointer<Float>
    private let readCount = AtomicInt()
    private let writeCount = AtomicInt()

    init(capacity: Int) {
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
    }

    deinit {
        storage.deallocate()
    }

    var availableToRead: Int { writeCount.value - readCount.value }
    var availableToWrite: Int { capacity - availableToRead }

    /// 生產者呼叫。回傳實際寫入的樣本數。
    @discardableResult
    func write(_ src: UnsafePointer<Float>, count: Int) -> Int {
        let w = writeCount.value
        let r = readCount.value
        let n = min(count, capacity - (w - r))
        guard n > 0 else { return 0 }
        copy(n, at: w) { start, len, done in (storage + start).update(from: src + done, count: len) }
        writeCount.add(n)
        return n
    }

    /// 消費者呼叫。回傳實際讀出的樣本數。
    @discardableResult
    func read(into dst: UnsafeMutablePointer<Float>, count: Int) -> Int {
        let r = readCount.value
        let w = writeCount.value
        let n = min(count, w - r)
        guard n > 0 else { return 0 }
        copy(n, at: r) { start, len, done in (dst + done).update(from: storage + start, count: len) }
        readCount.add(n)
        return n
    }

    /// 只能在生產者與消費者都停下來時呼叫（例如 seek、換曲）。
    func reset() {
        readCount.value = 0
        writeCount.value = 0
    }

    /// 把 n 個樣本拆成「到尾端」與「從頭開始」兩段處理。
    @inline(__always)
    private func copy(_ n: Int, at position: Int, _ body: (_ start: Int, _ len: Int, _ done: Int) -> Void) {
        let start = position % capacity
        let first = min(n, capacity - start)
        body(start, first, 0)
        if first < n { body(0, n - first, first) }
    }
}

/// render thread 與控制端共用的整數旗標／計數器。
final class AtomicInt: @unchecked Sendable {
    private let raw: OpaquePointer
    init(_ value: Int = 0) { raw = ca_atomic_int64_create(Int64(value)) }
    deinit { ca_atomic_int64_destroy(raw) }
    var value: Int {
        get { Int(ca_atomic_int64_load(raw)) }
        set { ca_atomic_int64_store(raw, Int64(newValue)) }
    }
    @discardableResult func add(_ delta: Int) -> Int { Int(ca_atomic_int64_add(raw, Int64(delta))) }
}
