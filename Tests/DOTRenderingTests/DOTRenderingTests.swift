import CoreGraphics
import DOTLanguage
import DOTRendering
import SwiftLayoutRendering
import PDFKit
import Testing

@Test func dotPDFDrawsTheGraphOnOnePaperPage() async throws {
    let drawing = try await dotDrawing(for: #"""
        digraph {
            a [label="Start <one>"]
            a -> b [label="first & only"]
        }
        """#)

    let data = try drawing.pdfData()
    let pdf = try #require(PDFDocument(data: data))
    #expect(pdf.pageCount == 1)
    let page = try #require(pdf.page(at: 0))
    #expect(page.bounds(for: .mediaBox) == CGRect(x: 0, y: 0, width: 612, height: 792))

    let text = page.string ?? ""
    #expect(text.contains("Start <one>"))
    #expect(text.contains("first & only"))
}

@Test func dotPDFScalesALargeGraphIntoTheMargins() async throws {
    let edges = (0..<40).map { "n\($0) -> n\($0 + 1)" }.joined(separator: "\n")
    let drawing = try await dotDrawing(for: "digraph {\n\(edges)\n}")
    let margin: CGFloat = 54

    let data = try drawing.pdfData(margin: margin)
    let pdf = try #require(PDFDocument(data: data))
    let page = try #require(pdf.page(at: 0))
    let text = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))
    let bounds = try #require(text?.bounds(for: page))

    #expect(!bounds.isEmpty)
    #expect(bounds.minX >= margin - 1)
    #expect(bounds.minY >= margin - 1)
    #expect(bounds.maxX <= 612 - margin + 1)
    #expect(bounds.maxY <= 792 - margin + 1)
}

@Test func dotPDFRejectsEmptyGraphsAndImpossiblePages() async throws {
    let empty = DOTDrawing(scene: .init(nodes: [], routes: [], edgeLabels: [:],
                                  directed: true, bounds: .zero), sources: [:])
    #expect(throws: GraphPDFError.self) {
        _ = try empty.pdfData()
    }

    let drawing = try await dotDrawing(for: "digraph { a }")
    #expect(throws: GraphPDFError.self) {
        _ = try drawing.pdfData(margin: 400)
    }
}

private func dotDrawing(for source: String) async throws -> DOTDrawing {
    let preview = try await DOTProviderSession().analyzeGraph(
        .init(text: source, revision: .init(1)))
    guard case .graph(let graph) = preview else {
        Issue.record("Expected a drawable graph")
        throw GraphPDFError.emptyGraph
    }
    return try await DOTLayout().draw(graph)
}

@Test func dotScenePreservesSourceIdentityAndEngineRoutes() async throws {
    let source = #"""
        digraph {
            rankdir=LR
            a [label="Start <one>"]
            a -> b [label="first & only"]
            a -> b [label="parallel"]
            b -> a [label="return"]
            b -> b [label="loop"]
        }
        """#
    let drawing = try await dotDrawing(for: source)
    #expect(drawing.scene.directed)
    #expect(drawing.scene.nodes.count == 2)
    #expect(drawing.sources.values.contains { $0.label == "Start <one>" && $0.range.length == 1 })
    #expect(drawing.scene.routes.count == 4)
    #expect(drawing.scene.routes.filter { $0.from == 0 && $0.to == 1 }.count == 2)
    #expect(drawing.scene.routes.contains { $0.from == 1 && $0.to == 0 })
    #expect(drawing.scene.routes.contains { $0.from == 1 && $0.to == 1 })
    #expect(drawing.scene.routes.contains { $0.isSelfLoop })
    #expect(Set(drawing.scene.routes.compactMap { drawing.scene.edgeLabels[$0.id] })
            == ["first & only", "parallel", "return", "loop"])
    #expect(drawing.scene.routes.allSatisfy { !$0.segments.isEmpty && $0.labelPosition != nil })
    #expect(!drawing.scene.bounds.isEmpty)
    for node in drawing.scene.nodes {
        #expect(drawing.sources[node.id] != nil)
        #expect(drawing.scene.bounds.contains(node.center))
    }
    let svg = drawing.svgBody()
    #expect(svg.contains("Start &lt;one&gt;"))
    #expect(svg.contains("first &amp; only"))
    #expect(svg.contains("class=\"arrow\""))
    #expect(!svg.contains("<html")) // Browser policy and the page shell belong to the client.
    let undirected = try await dotDrawing(for: "graph { a -- b }")
    #expect(!undirected.scene.directed)
    #expect(!undirected.svgBody().contains("<polygon"))
}

@Test func dotRendererAcceptsConsumerBudgetsAndCancellation() async throws {
    let preview = try await DOTProviderSession().analyzeGraph(
        .init(text: "digraph { a -> b }", revision: .init(1)))
    guard case .graph(let graph) = preview else {
        Issue.record("Expected a drawable graph")
        return
    }
    await #expect(throws: DOTLayout.Failure.self) {
        _ = try await DOTLayout(maximumNodes: 1).draw(graph)
    }
    await #expect(throws: DOTLayout.Failure.self) {
        _ = try await DOTLayout(maximumEdges: 0).draw(graph)
    }
    // Cancel before entering the actor, rather than racing a fast native call.
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await DOTLayout().draw(graph)
    }
    await #expect(throws: CancellationError.self) { _ = try await task.value }
}
