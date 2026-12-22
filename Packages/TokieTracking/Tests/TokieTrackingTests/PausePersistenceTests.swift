import Foundation
import Testing
import TokieCore
@testable import TokieTracking

@Suite struct PausePersistenceTests {
    @Test func aRestartedCollectorIsStillPaused() throws {
        let store = TokieStore(try DatabaseManager(inMemory: ()))
        let first = try ActivityCollector(store: store)
        #expect(first.snapshot.paused == false)
        first.setPaused(true)
        first.flushAndClose() // waits for the tracking queue

        #expect(try ActivityCollector(store: store).snapshot.paused == true)

        first.setPaused(false)
        first.flushAndClose()
        #expect(try ActivityCollector(store: store).snapshot.paused == false)
    }
}
