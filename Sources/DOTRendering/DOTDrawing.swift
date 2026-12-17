import CoreGraphics
import Foundation
import DOTLanguage
import SwiftLayout
import SwiftLayoutRendering

/// DOT source metadata stays alongside the generic scene, never inside the
/// layout/export backends. Consumers can reveal source without parsing labels.
public struct DOTDrawing: Sendable {
    public let scene: GraphDrawing
    public let sources: [UInt64: DOTGraph.Node]
    public init(scene: GraphDrawing, sources: [UInt64: DOTGraph.Node]) {
        self.scene = scene
        self.sources = sources
    }
    public func svgBody() -> String { GraphSVG.body(for: scene) }
    public func pdfData(pageSize: CGSize = CGSize(width: 612, height: 792), margin: CGFloat = 54,
                        creator: String? = nil, title: String? = nil) throws -> Data {
        try GraphPDF.pdfData(for: scene, pageSize: pageSize, margin: margin, creator: creator, title: title)
    }
}

/// Serializes the synchronous native layout calls off the UI actor.
public actor DOTLayout {
    private let maximumNodes: Int
    private let maximumEdges: Int

    /// Limits are consumer policy. ModEdit supplies its interactive budget;
    /// other consumers can choose their own without changing language parsing.
    public init(maximumNodes: Int = .max, maximumEdges: Int = .max) {
        self.maximumNodes = max(0, maximumNodes)
        self.maximumEdges = max(0, maximumEdges)
    }

    public enum Failure: LocalizedError {
        case tooLarge(nodes: Int, edges: Int)
        public var errorDescription: String? {
            switch self {
            case .tooLarge(let nodes, let edges):
                return "DOT rendering supports up to \(nodes) nodes and \(edges) edges."
            }
        }
    }

    public func draw(_ graph: DOTGraph) throws -> DOTDrawing {
        try Task.checkCancellation()
        guard graph.nodes.count <= maximumNodes, graph.edges.count <= maximumEdges else {
            throw Failure.tooLarge(nodes: maximumNodes, edges: maximumEdges)
        }
        guard !graph.nodes.isEmpty else {
            return .init(scene: .init(title: "DOT graph", nodes: [], routes: [], edgeLabels: [:], directed: graph.directed, bounds: .zero), sources: [:])
        }

        // Use input-order IDs, not endpoint pairs: parallel edges and cycles
        // must preserve their own engine routes and labels. IDs are scene-local.
        var nodeIDs: [String: UInt64] = [:]
        let nodes = graph.nodes.enumerated().map { index, node in
            let id = UInt64(index)
            nodeIDs[node.id] = id
            let size = Self.nodeSize(for: node.label)
            return FfiNode(id: id, width: Float(size.width), height: Float(size.height),
                           rankHint: nil, rankConstraint: .preferred)
        }
        var labels: [UInt64: String] = [:]
        let edges = graph.edges.enumerated().compactMap { index, edge -> FfiEdge? in
            guard let from = nodeIDs[edge.from], let to = nodeIDs[edge.to] else { return nil }
            let id = UInt64(index)
            let label = edge.label.map { String($0.prefix(160)) }
            if let label, !label.isEmpty { labels[id] = label }
            return FfiEdge(id: id, from: from, to: to,
                           labelWidth: labels[id].map { Float(Self.textWidth($0, size: 11) + 10) },
                           labelHeight: labels[id].map { _ in 22 })
        }
        let config = FfiConfig(hGap: 32, vGap: 52, relaxPasses: 2, sweeps: 4,
                               algorithm: .brandesKopf, routing: .bezier,
                               direction: graph.leftToRight ? .leftToRight : .topToBottom)
        let layout = try SwiftLayout.layout(nodes: nodes, edges: edges, config: config)
        try Task.checkCancellation()

        let positioned = layout.positions.compactMap { position -> GraphDrawing.Node? in
            guard let index = Int(exactly: position.id), nodes.indices.contains(index) else { return nil }
            return .init(id: position.id, label: Self.visibleLabel(graph.nodes[index].label),
                         size: CGSize(width: CGFloat(nodes[index].width), height: CGFloat(nodes[index].height)),
                         center: CGPoint(x: CGFloat(position.x), y: CGFloat(position.y)))
        }
        var bounds = CGRect(x: CGFloat(layout.bounds.minX), y: CGFloat(layout.bounds.minY),
                            width: CGFloat(layout.bounds.width), height: CGFloat(layout.bounds.height))
        // The engine reserves label space, but exported/scrollable bounds must
        // also include the actual pill dimensions used by every backend.
        for route in layout.routes {
            guard let position = route.labelPosition, let label = labels[route.id] else { continue }
            let width = Self.textWidth(label, size: 11) + 10
            bounds = bounds.union(CGRect(x: CGFloat(position.x) - width / 2,
                                         y: CGFloat(position.y) - 11, width: width, height: 22))
        }
        let scene = GraphDrawing(title: "DOT graph", nodes: positioned, routes: layout.routes,
            edgeLabels: labels, directed: graph.directed, bounds: bounds)
        let sources = Dictionary(uniqueKeysWithValues: graph.nodes.enumerated().map { (UInt64($0.offset), $0.element) })
        return .init(scene: scene, sources: sources)
    }

    private static func nodeSize(for label: String) -> CGSize {
        let lines = visibleLabel(label).split(separator: "\n", omittingEmptySubsequences: false)
        let width = lines.map { textWidth(String($0), size: 13) }.max() ?? 0
        return CGSize(width: max(54, width + 22), height: CGFloat(max(1, lines.count)) * 17 + 14)
    }

    private static func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        GraphText.width(text, size: size)
    }

    private static func visibleLabel(_ label: String) -> String {
        label.prefix(160).split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(3).joined(separator: "\n")
    }
}
