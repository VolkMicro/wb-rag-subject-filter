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

## Сужение по версии устройства (1.2.0)

Если вопрос называет версию — «v.2», «v2», «v 2», «версия 2», «в.2» — выдача сужается до страниц
этой версии. Остаются:

* страницы **без версии** в заголовке (общие для семейства, например `WB-MR6C/NC …`) — ответ часто
  лежит именно там;
* страницы **без субъекта** (общие статьи), как и для фильтра по устройству.

**Предохранитель.** Если у этого устройства в корпусе нет страниц запрошенной версии (опечатка,
номер версии прошивки, несуществующий ревизион) — сужение не применяется, иначе выдача опустела бы.
Проверка существования кэшируется на 10 минут и ограничена целью поиска (агентом).

Версия берётся из заголовка в метаданных фрагмента — корпус пересобирать не нужно.

### Замер (03.10.2026, живой корпус прода, 102 пробы)

Пробы сгенерированы из самого корпуса (`wb-discourse-rag-maker/eval/gen_version_probes.rb`):
16 семейств, 34 пары «семейство + версия», по три одинаковых вопроса о характеристиках —
различает их только версия.

| | первая | топ-3 | топ-10 | средний ранг | чужих версий в топ-5 |
|---|---|---|---|---|---|
| только фильтр по устройству | 36 | 63 | 87 | 2.83 | 119 из 510 |
| **+ фильтр по версии** | **51** | **71** | **89** | **2.40** | **9** |

Помогло 16 пробам, помешало 0, p = 0.00003 (точный парный тест). Девять оставшихся мест —
срабатывание предохранителя.

Альтернативу (версию в метке чанка) замерили и отвергли: 38/102 первых мест против 51, плюс $0.33
на каждую пересборку и ослабленный дедуп, см. `wb-discourse-rag-maker` 833b2c3.
