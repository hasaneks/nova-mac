import Foundation
import Testing
@testable import NovaCore

struct WidgetCollisionResolverTests {
    typealias Box = WidgetCollisionResolver.Box

    @Test func clearWidgetsStay() {
        let moves = WidgetCollisionResolver.resolve(widgets: [Box(x: 0.6, y: 0.6, width: 0.2, height: 0.2)],
                                                    obstacles: [Box(x: 0, y: 0, width: 0.2, height: 0.2)])
        #expect(moves.isEmpty)
    }

    @Test func overlappingWidgetMovesToNearestFreeSpot() throws {
        let native = Box(x: 0, y: 0, width: 0.24, height: 0.37)
        let widget = Box(x: 0.05, y: 0.05, width: 0.14, height: 0.18)
        let move = try #require(WidgetCollisionResolver.resolve(widgets: [widget], obstacles: [native])[0])
        let moved = Box(x: move.x, y: move.y, width: widget.width, height: widget.height)
        #expect(!moved.intersects(native))
        #expect(moved.x >= 0 && moved.y >= 0 && moved.x + moved.width <= 1 && moved.y + moved.height <= 1)
        // Nearest: just to the right of the native widget, roughly the same height.
        #expect(moved.x < 0.35 && moved.y < 0.2)
    }

    @Test func movedWidgetsDoNotLandOnEachOtherOrOnClearOnes() throws {
        let native = Box(x: 0.3, y: 0.3, width: 0.3, height: 0.3)
        let a = Box(x: 0.35, y: 0.35, width: 0.12, height: 0.12)
        let b = Box(x: 0.4, y: 0.4, width: 0.12, height: 0.12)
        let clear = Box(x: 0.62, y: 0.35, width: 0.12, height: 0.12)
        let moves = WidgetCollisionResolver.resolve(widgets: [a, b, clear], obstacles: [native])
        #expect(moves[2] == nil)
        let ma = try #require(moves[0]), mb = try #require(moves[1])
        let boxA = Box(x: ma.x, y: ma.y, width: a.width, height: a.height)
        let boxB = Box(x: mb.x, y: mb.y, width: b.width, height: b.height)
        #expect(!boxA.intersects(boxB) && !boxA.intersects(native) && !boxB.intersects(native))
        #expect(!boxA.intersects(clear) && !boxB.intersects(clear))
    }

    @Test func noRoomKeepsThePlace() {
        let wall = Box(x: 0, y: 0, width: 1, height: 1)
        #expect(WidgetCollisionResolver.resolve(widgets: [Box(x: 0.1, y: 0.1, width: 0.2, height: 0.2)], obstacles: [wall]).isEmpty)
    }
}
