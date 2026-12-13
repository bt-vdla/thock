import Testing
@testable import Thock

struct MusicPlaybackStateTests {
    @Test func startsNotPlaying() {
        #expect(MusicPlaybackState().isPlaying == false)
    }

    @Test func acceptsResultsFromTheCurrentGeneration() {
        let state = MusicPlaybackState()
        let generation = state.currentGeneration
        #expect(state.publish(true, generation: generation))
        #expect(state.isPlaying)
        #expect(state.publish(false, generation: generation))
        #expect(state.isPlaying == false)
    }

    @Test func resetClearsTheValue() {
        let state = MusicPlaybackState()
        state.publish(true, generation: state.currentGeneration)
        state.reset()
        #expect(state.isPlaying == false)
    }

    @Test func dropsAQueryThatWasInFlightWhenPollingStopped() {
        let state = MusicPlaybackState()
        let staleGeneration = state.currentGeneration
        state.reset()
        #expect(state.publish(true, generation: staleGeneration) == false)
        #expect(state.isPlaying == false)
    }

    @Test func dropsAStaleQueryAfterPollingRestarted() {
        let state = MusicPlaybackState()
        let first = state.currentGeneration
        state.reset()
        let second = state.currentGeneration
        #expect(first != second)
        #expect(state.publish(true, generation: second))
        #expect(state.publish(false, generation: first) == false)
        #expect(state.isPlaying)
    }
}
