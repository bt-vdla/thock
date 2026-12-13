import Testing
@testable import Thock

struct FixedRingTests {
    @Test func popsInTheOrderPushed() {
        let ring = FixedRing<Int>(capacity: 4)
        #expect(ring.isEmpty)
        #expect(ring.pop() == nil)
        for value in 1...3 {
            #expect(ring.push(value))
        }
        #expect(ring.count == 3)
        #expect(ring.pop() == 1)
        #expect(ring.pop() == 2)
        #expect(ring.pop() == 3)
        #expect(ring.pop() == nil)
    }

    @Test func refusesPushesWhenFullAndKeepsWhatItHolds() {
        let ring = FixedRing<Int>(capacity: 2)
        #expect(ring.push(1))
        #expect(ring.push(2))
        #expect(ring.isFull)
        #expect(!ring.push(3))
        #expect(ring.count == 2)
        #expect(ring.pop() == 1)
        #expect(ring.push(3))
        #expect(ring.pop() == 2)
        #expect(ring.pop() == 3)
    }

    @Test func wrapsAroundItsStorage() {
        let ring = FixedRing<Int>(capacity: 3)
        var next = 0
        var expected = 0
        // Many more elements than slots, pushed and popped in uneven steps
        for round in 0..<50 {
            for _ in 0..<(round % 3 + 1) where !ring.isFull {
                ring.push(next)
                next += 1
            }
            for _ in 0..<(round % 2 + 1) {
                guard let value = ring.pop() else { break }
                #expect(value == expected)
                expected += 1
            }
        }
        while let value = ring.pop() {
            #expect(value == expected)
            expected += 1
        }
        #expect(expected == next)
    }

    @Test func removeAllEmptiesTheRingForReuse() {
        let ring = FixedRing<Int>(capacity: 3)
        ring.push(1)
        ring.push(2)
        ring.pop()
        ring.push(3)
        ring.removeAll()
        #expect(ring.isEmpty)
        #expect(ring.pop() == nil)
        for value in 4...6 {
            #expect(ring.push(value))
        }
        #expect(ring.pop() == 4)
        #expect(ring.pop() == 5)
        #expect(ring.pop() == 6)
    }

    @Test func carriesPlainValueStructs() {
        struct Request: Equatable {
            let record: Int
            let gains: (left: Float, right: Float)
            static func == (a: Request, b: Request) -> Bool {
                a.record == b.record && a.gains == b.gains
            }
        }
        let ring = FixedRing<Request>(capacity: 2)
        ring.push(Request(record: 7, gains: (0.5, 1)))
        #expect(ring.pop() == Request(record: 7, gains: (0.5, 1)))
    }
}
