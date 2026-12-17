# DOT LanguageKit

An independent, permanent ModEdit provider for Graphviz DOT. It uses Lexer's
grammar-driven restart-and-converge tokenizer and Parser's shared delimiter
recovery substrate. The package validates graph headers, graph delimiters, and
directed/undirected edge operators without depending on ModEdit.

## Optional rendering

Use `DOTLanguage` alone for parsing and language services. The new `DOTRendering`
product adds native layout and export through Swift-Layout; the parser target
does not import it. Package-level dependency resolution still includes Layout.
The package now requires iOS 15 for this dependency (macOS remains 13).

```swift
import DOTLanguage
import DOTRendering

let preview = try await DOTProviderSession().analyzeGraph(snapshot)
if case .graph(let graph) = preview {
    let drawing = try await DOTLayout(maximumNodes: 200, maximumEdges: 400).draw(graph)
    let body = drawing.svgBody() // Embeddable SVG/HTML, without a page shell.
    let pdf = try drawing.pdfData(creator: "My application")
    // drawing.scene is consumed by SwiftLayoutRendering.GraphDrawingView.
    // drawing.sources[nodeID] retains the original DOT node and source range.
}
```

Budgets are caller policy; the default renderer has no editor-specific limit.
Node IDs are valid within a drawing, not stable identities across reparses.
Displayed labels are bounded (160 characters, three node lines); source metadata
retains full labels. Edge IDs preserve parallel edges, cycles and self-loops.
Cancellation is checked around the synchronous native call, which cannot itself
be interrupted. Rendering neither edits source nor owns stale-result policy.

Local release candidate: publish Swift-Layout 0.0.8 first, raise this package's
minimum to that release, then publish DOT-LanguageKit 0.3.0. Current local testing
uses an edited Swift-Layout dependency; published 0.0.7 does not contain the new
rendering product. The iOS deployment change is part of this minor release.
