import Foundation
import Testing

// Import the executable's internal namespace so we can exercise
// `AXHelper.walkFirst` directly with plain Swift values. This is the pure core
// behind `findFirstDescendant` / `findRemoveMenuItem` (used by the new
// `tapback-remove` command, #70). The AX-facing wrappers are UI-bound and
// cannot be tested headlessly; the traversal logic is tested here in isolation.
@testable import ax_helper

// MARK: - Test tree fixture

/// Plain-Swift tree node mirroring the fixture in FindLastDescendantTests.
/// Children are declared in visit order — `walkFirst` walks them left-to-right.
private final class Node {
    let id: Int
    let children: [Node]
    init(_ id: Int, _ children: [Node] = []) {
        self.id = id
        self.children = children
    }
}

private func kids(_ n: Node) -> [Node] { n.children }

@Suite("AXHelper.walkFirst traversal")
struct WalkFirstTests {

    // MARK: - Predicate & ordering

    @Test("No match returns nil")
    func noMatchReturnsNil() {
        let tree = Node(1, [Node(2), Node(3, [Node(4)])])
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { _ in false },
            maxDepth: 10,
            skipRoot: false
        )
        #expect(result == nil)
    }

    @Test("Root match is returned before any descendant")
    func rootMatchReturnedFirst() {
        let tree = Node(42, [Node(42), Node(42)])
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { $0.id == 42 },
            maxDepth: 10,
            skipRoot: false
        )
        // The root is visited first in pre-order; even though descendants also
        // match, the root instance must be the one returned.
        #expect(result != nil)
        #expect(result === tree)
    }

    @Test("Returns FIRST match in pre-order DFS when multiple descendants match")
    func firstMatchInDFSOrderWins() {
        //   root(1)
        //   ├─ 2
        //   │  └─ 100   <- match A (first in pre-order, should win)
        //   ├─ 3
        //   │  └─ 101   <- match B (later)
        //   └─ 4
        let tree = Node(1, [
            Node(2, [Node(100)]),
            Node(3, [Node(101)]),
            Node(4)
        ])
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { $0.id >= 100 },
            maxDepth: 10,
            skipRoot: false
        )
        #expect(result?.id == 100)
    }

    @Test("Shallower earlier match wins over deeper later match")
    func shallowEarlierMatchWinsOverDeeper() {
        //   root(1)
        //   ├─ 100        <- depth 1, match A (first, should win)
        //   └─ 2
        //      └─ 3
        //         └─ 101  <- depth 3, match B
        let tree = Node(1, [
            Node(100),
            Node(2, [Node(3, [Node(101)])])
        ])
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { $0.id >= 100 },
            maxDepth: 10,
            skipRoot: false
        )
        #expect(result?.id == 100)
    }

    // MARK: - Short-circuit

    @Test("Stops walking after the first match (predicate not called on later nodes)")
    func shortCircuitsAfterFirstMatch() {
        // Pre-order: 1, 2, 100(match), then 3, 101, 4 must NOT be visited.
        let tree = Node(1, [
            Node(2, [Node(100)]),
            Node(3, [Node(101)]),
            Node(4)
        ])
        var visited: [Int] = []
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { node in
                visited.append(node.id)
                return node.id == 100
            },
            maxDepth: 10,
            skipRoot: false
        )
        #expect(result?.id == 100)
        // Nodes after the match (3, 101, 4) are never evaluated.
        #expect(visited == [1, 2, 100])
    }

    // MARK: - Depth bounds

    @Test("Nodes beyond maxDepth are not visited")
    func respectsMaxDepth() {
        // Chain: root(0) -> 2(1) -> 3(2) -> 100(3). maxDepth=2 visits root & 2 only.
        let tree = Node(1, [Node(2, [Node(3, [Node(100)])])])
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { $0.id == 100 },
            maxDepth: 2,
            skipRoot: false
        )
        #expect(result == nil)
    }

    @Test("Match exactly at maxDepth boundary is found; one past is not")
    func maxDepthBoundaryInclusive() {
        let deep = Node(1, [Node(2, [Node(3, [Node(4)])])])

        let atBoundary = AXHelper.walkFirst(
            root: deep,
            children: kids,
            matches: { $0.id == 3 },
            maxDepth: 3,
            skipRoot: false
        )
        #expect(atBoundary?.id == 3)

        let justPast = AXHelper.walkFirst(
            root: deep,
            children: kids,
            matches: { $0.id == 4 },
            maxDepth: 3,
            skipRoot: false
        )
        #expect(justPast == nil)
    }

    // MARK: - skipRoot semantics

    @Test("skipRoot=true ignores a root match but still walks children")
    func skipRootIgnoresRootButWalksChildren() {
        // Root (id=100) would match but is skipped; a matching descendant is
        // still returned. Distinct ids prove the descendant — not the root — wins.
        let tree = Node(100, [Node(2), Node(3, [Node(999)])])
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { $0.id == 999 || $0.id == 100 },
            maxDepth: 10,
            skipRoot: true
        )
        #expect(result?.id == 999)
    }

    @Test("skipRoot=true returns nil when only the root matches")
    func skipRootNilWhenOnlyRootMatches() {
        let tree = Node(100, [Node(2), Node(3)])
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { $0.id == 100 },
            maxDepth: 10,
            skipRoot: true
        )
        #expect(result == nil)
    }

    @Test("skipRoot does not cascade into descendant recursion")
    func skipRootDoesNotCascade() {
        // Only the direct child (id=100) matches. If skipRoot incorrectly
        // cascaded, that child would be suppressed and the result would be nil.
        let tree = Node(1, [Node(100), Node(2)])
        let result = AXHelper.walkFirst(
            root: tree,
            children: kids,
            matches: { $0.id == 100 },
            maxDepth: 10,
            skipRoot: true
        )
        #expect(result?.id == 100)
    }
}
