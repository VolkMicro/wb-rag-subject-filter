# wb-rag-subject-filter

Scopes Discourse-AI RAG retrieval to the device/software named in the search query, so a
`WB-MAP3E` question can never pull a `WB-MAP12H` register row (cross-device conflation, B2).

## How it works

- `RagDocumentFragment.search` is prepended to stash the query in a thread-local.
- `DiscourseAi::Embeddings::Schema#asymmetric_similarity_search` is prepended to wrap the builder
  block and add `WHERE subject = <device> OR aliases @> <device> OR subject IS NULL` after the
  original join.
- `aliases` (since 1.1.0) holds the device codes of the wiki redirects that point at the page, in
  lower case: the wiki keeps a page under one canonical name (`WB-MSW v.4 Sensor`) while customers
  ask by the old glued code (`WB-MSW4`). Without them an exact-match subject filter drops the whole
  device documentation for such a question. Corpora built before 1.1.0 have no `aliases` key — the
  clause is then simply never true, so the plugin keeps working as in 1.0.0.
- Only fires when the thread-local is set (i.e. inside a RAG search) — post/topic embedding
  searches are untouched.

## Safety / reversibility

- Fragments with `metadata->>'subject' IS NULL` are **always kept** → an untagged corpus is a
  total no-op. Bots on the old (untagged) corpus behave exactly as before.
- Rollback: remove this plugin directory and restart. The corpus is unaffected.

## Validated on prod 2026-07-09 (in-process, before install)

MAP3E: 6 wrong-device → 0. MR6C / MSW: 10/10 correct-device. Old-corpus agents: no-op.

## Deploy note

Discourse loads plugins only at boot. After copying this dir into the container's
`plugins/`, a full `sv restart unicorn` is required (pitchfork refork / USR2 does NOT reload
code from disk). Also `kill -9` stale sidekiq daemons so the bot (which runs in sidekiq) picks
up the new code — see the wb-rag-encoding-fix deploy notes for the same gotcha.
