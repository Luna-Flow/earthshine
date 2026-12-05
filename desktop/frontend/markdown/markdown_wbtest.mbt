// Structural tests for the markdown renderer. Rabbita's Html is opaque, so
// the tests assert on the number of block-level nodes a document produces and
// on the pure text helpers.

///|
test "workspace file fences become cards only after the fence closes" {
  inspect(
    markdown_nodes(
      "intro\n\n```openseek-file\nreports/matrix.xlsx\n```\n\noutro",
    ).length(),
    content="3",
  )
  inspect(
    markdown_nodes("```openseek-file\nreports/matrix.xlsx").length(),
    content="1",
  )
  // Invalid references stay ordinary code so a model cannot make the
  // renderer hide a path that does not satisfy the portable-reference rules.
  inspect(
    markdown_nodes("```openseek-file\n../matrix.xlsx\n```").length(),
    content="1",
  )
}

///|
fn first_paragraph(block : @cmark.Block) -> @cmark.BlockParagraph? {
  match block {
    Paragraph(node) => Some(node.v)
    Blocks(node) => {
      for child in node.v.iter() {
        if first_paragraph(child) is Some(para) {
          return Some(para)
        }
      }
      None
    }
    _ => None
  }
}

///|
test "plain text flattens inline trees" {
  let doc = @cmark.Doc::from_string("some **bold** and `code`", strict=false)
  guard first_paragraph(doc.block) is Some(para) else {
    fail("expected a paragraph")
  }
  inspect(plain_text(para.inline), content="some bold and code")
}

///|
test "file-path shapes are recognized" {
  // Slash-bearing relative and absolute paths.
  assert_true(is_file_path("frontend/view.mbt"))
  assert_true(is_file_path("/Users/me/Documents/Earthshine/s1/main.mbt"))
  assert_true(is_file_path("./src/lib.rs"))
  // Bare filenames with a known extension.
  assert_true(is_file_path("README.md"))
  assert_true(is_file_path("moon.pkg"))
  assert_true(is_file_path("config.json"))
  // Position suffixes do not become part of the extension. The raw link is
  // still preserved for the host's exact-file-first existence check.
  assert_true(
    is_file_path(
      "/Users/me/Documents/Earthshine/desktop/frontend/update.mbt:2738",
    ),
  )
  assert_true(is_file_path("frontend/update.mbt:12345"))
  assert_true(is_file_path("frontend/update.mbt:2738:17"))
  assert_true(is_file_path("frontend/update.mbt#L2738"))
  // Stray surrounding whitespace in a destination is tolerated.
  assert_true(is_file_path(" view.mbt "))
}

///|
test "bare filenames and slash paths alike are clickable" {
  // Exactly the tokens from a real transcript: bare `.mbt` names and
  // slash-bearing paths both qualify; a directory and a bare word do not.
  assert_true(is_file_path("array_nonjs.mbt"))
  assert_true(is_file_path("core/builtin/array_nonjs_test.mbt"))
  assert_true(is_file_path("core/builtin/arraycore_nonjs.mbt"))
  assert_true(is_file_path("array.mbt"))
  assert_true(is_file_path("view.mbt"))
  assert_true(is_file_path("array_test.mbt"))
  assert_false(is_file_path("core"))
  assert_false(is_file_path("core/array/"))
  assert_false(is_file_path("_nonjs"))
}

///|
test "slash paths accept any extension; bare names need a known one" {
  // A `/` makes it a path: any plausible extension lights up, even ones the
  // bare-name allowlist omits.
  assert_true(is_file_path("~/Documents/openseek-deck/dist/openseek.pptx"))
  assert_true(is_file_path("pages/*.page.toml"))
  assert_true(is_file_path("build/out/report.xyz"))
  // A bare name still needs a recognized type.
  assert_true(is_file_path("slides.pptx"))
  assert_true(is_file_path("diagram.png"))
  assert_false(is_file_path("report.xyz"))
  // A trailing slash is a directory.
  assert_false(is_file_path("~/Documents/openseek-deck/"))
}

///|
test "non-paths are left alone" {
  // Identifiers and prose, not files.
  assert_false(is_file_path("OpenFile"))
  assert_false(is_file_path("self.value"))
  assert_false(is_file_path("a.b"))
  assert_false(is_file_path("moon check --target js"))
  assert_false(is_file_path(""))
  // URLs and fragments stay as ordinary links/text.
  assert_false(is_file_path("https://example.com/readme.md"))
  assert_false(is_file_path("mailto:me@example.com"))
  assert_false(is_file_path("#section"))
  // Dotfiles have an empty stem, so they are not treated as an extension.
  assert_false(is_file_path(".gitignore"))
}

///|
test "only a completed explicitly marked file invokes the interactive renderer" {
  let rendered : Array[String] = []
  let render = (file : @workspace_file_ref.WorkspaceFileRef) => {
    rendered.push(file.path)
    @html.nothing
  }
  for
    (info, closed, deferred) in [
      ("openseek-file", true, false),
      ("openseek-file artifact", false, false),
      ("openseek-file artifact", true, true),
    ] {
    let closing = if closed { "\n```" } else { "" }
    ignore(
      markdown_nodes(
        "```\{info}\nscratch/artifact/page.html\{closing}",
        artifact_view=render,
        defer_artifacts=deferred,
      ),
    )
  }
  assert_true(rendered.is_empty())
  ignore(
    markdown_nodes(
      "```openseek-file artifact\nscratch/artifact/page.html\n```",
      artifact_view=render,
    ),
  )
  assert_eq(rendered, ["scratch/artifact/page.html"])
}

///|
let stream_documents : Array[String] = [
  "# Title\n\nIntro paragraph with a [link](https://example.com) and `code`.\n\n## Lists\n\n- one\n- two\n  - nested a\n  - nested b\n\n- loose item\n\n- another loose\n\n1. first\n2. second\n\n   continued paragraph\n\n3. third\n\nAfter the list.\n\n> quoted line\n> second\n\n> another quote\n\nDone.",
  "Before\n\n```moonbit\nfn main {\n\n  println(\"hi\")\n\n}\n```\n\nBetween\n\n~~~text\nplain\n\nwith blanks\n~~~\n\nAfter fence\n\n    indented code\n\n    still code\n\nEnd.",
  "| a | b |\n| - | - |\n| 1 | 2 |\n\nText after table.\n\n---\n\nSetext\n======\n\n<div>\n\nhtml block\n\n</div>\n\nTail **bold** and *em* and https://example.com/x.",
  "Refs [one][a] and [two].\n\nMore text\n\n[a]: https://example.com/a\n[two]: https://example.com/two\n\nFin.",
  "Claim[^1] here.\n\nMore text.\n\n[^1]: Source [doc](https://example.com).\n\nEnd.",
  "para\n\n```\nunterminated\n\nstill code", "a\r\n\r\nb\r\n\r\n- c\r\n\r\n- d\r\n\r\ne",
  "intro\n\n$$\nx = 1\n\ny = 2\n$$\n\n```math\na\n\nb\n```\n\nend",
]

///|
fn render_json(nodes : Array[@html.Html]) -> String {
  @js.Value::cast_from(nodes).to_json_string() catch {
    _ => "<unserialisable>"
  }
}

///|
test "stable chunks concatenate to the source and split at safe boundaries" {
  for doc in stream_documents {
    assert_eq(stable_chunks(doc).join(""), doc)
  }
  assert_true(stable_chunks(stream_documents[0]).length() > 3)
  // Definitions, fences with blank lines, loose lists and html never split
  // across the unsafe point.
  assert_eq(stable_chunks(stream_documents[3]).length(), 1)
  assert_eq(stable_chunks(stream_documents[4]).length(), 1)
  assert_eq(stable_chunks("- a\n\n- b").length(), 1)
  assert_eq(stable_chunks("```\na\n\nb\n```").length(), 1)
  assert_eq(stable_chunks("a\n\n  b").length(), 1)
  assert_eq(stable_chunks("<pre>\n\nx\n</pre>").length(), 1)
}

///|
test "chunked rendering equals whole-document rendering for every prefix" {
  for doc in stream_documents {
    let units = doc.to_array()
    let buf = StringBuilder()
    for ch in units {
      buf.write_char(ch)
      let prefix = buf.to_string()
      // Footnote fragment IDs come from a global counter; pin it so equal
      // structure serialises equally.
      next_footnote_scope.val = 0
      let whole = render_json(
        render_document(English, prefix, None, None, false, math_node, false),
      )
      // Render twice so the second pass is served from the chunk cache.
      for _ in 0..<2 {
        next_footnote_scope.val = 0
        let got = render_json(markdown_nodes(prefix))
        if got != whole {
          fail("mismatch for prefix \{prefix.escape()}")
        }
      }
    }
  }
}

///|
test "chunks rendered through a caller closure are not memoised" {
  let doc = "first $x$ chunk\n\nsecond\n\nthird"
  chunk_cache.clear()
  let calls = Ref(0)
  let counting = (tex : String, display : Bool) => {
    calls.val += 1
    math_node(tex, display)
  }
  // The closure's output depends on the caller, so the chunk that used it is
  // never stored (only the closure-free "second" chunk is): every render asks
  // the closure again.
  markdown_nodes(doc, render_math=counting) |> ignore
  let after_first = calls.val
  assert_true(after_first > 0)
  assert_eq(chunk_cache.entries.length(), 1)
  markdown_nodes(doc, render_math=counting) |> ignore
  assert_eq(calls.val, after_first * 2)
  assert_eq(chunk_cache.entries.length(), 1)
  // A render without a caller closure fills the same cache, but a chunk that
  // renders math always goes through the renderer, so it is never served
  // from there in place of the caller's closure.
  markdown_nodes(doc) |> ignore
  assert_eq(chunk_cache.entries.length(), 1)
  markdown_nodes(doc, render_math=counting) |> ignore
  assert_eq(calls.val, after_first * 3)
}

///|
test "measured caches are dropped when fonts finish loading" {
  chunk_cache.set("chunk", [])
  uml_cache.set("@startuml\n@enduml", Some("<svg/>"))
  invalidate_measured_caches()
  assert_eq(chunk_cache.entries.length(), 0)
  assert_eq(uml_cache.entries.length(), 0)
  assert_eq(uml_cache.chars, 0)
}
