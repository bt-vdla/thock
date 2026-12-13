import Foundation

/// First-in first-out queue over storage allocated once, when it is created. Pushing and popping
/// never allocate, so the render thread can use it. It does no synchronisation of its own: the
/// owner guards it, SoundManager hands voices between threads through rings under a lock the
/// render thread only ever tries.
///
/// Meant for plain values (no class references), so moving an element in or out never retains,
/// releases or frees anything.
final class FixedRing<Element> {
    let capacity: Int
    private let storage: UnsafeMutablePointer<Element?>
    private var head = 0
    private(set) var count = 0

    init(capacity: Int) {
        precondition(capacity > 0, "A ring needs room for at least one element")
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: nil, count: capacity)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    var isEmpty: Bool { count == 0 }
    var isFull: Bool { count == capacity }

    /// Appends at the back, false when the ring is full
    @discardableResult
    func push(_ element: Element) -> Bool {
        guard count < capacity else { return false }
        storage[(head + count) % capacity] = element
        count += 1
        return true
    }

    /// Takes the oldest element, nil when the ring is empty
    func pop() -> Element? {
        guard count > 0 else { return nil }
        let element = storage[head]
        storage[head] = nil
        head = (head + 1) % capacity
        count -= 1
        return element
    }

    func removeAll() {
        while pop() != nil {}
        head = 0
    }
}
