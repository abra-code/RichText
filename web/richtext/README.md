# richtext-markdown (web)

A plain JavaScript (ES modules) port of the RichText Markdown parser: the block and inline parser, the
autolinker and the document model. It runs in a browser and in Node, and uses only the language's standard library.

It is a port of the Kotlin parser under android/richtext and of the normative Swift parser under
Sources/RichText, and is kept in step with them: same names, same structure, same output.

Run the parity test (every Fixtures/markdown/*.md against Fixtures/expected/*.json) with:
`cd web/richtext && node --test`
