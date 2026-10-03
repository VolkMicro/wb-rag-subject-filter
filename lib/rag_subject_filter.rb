# frozen_string_literal: true
#
# Hard-form B2 retrieval filter: restrict RAG fragment retrieval to the device/software named in
# the query. Keys on rag_document_fragments.metadata->>'subject' (set by corpus_builder). Fragments
# with no subject (general/common pages) are ALWAYS kept, so shared docs stay reachable and an
# untagged (old) corpus is a total no-op.
module RagSubjectFilter
  DEVICE_RE   = /\bWB-?(?:M[0-9][0-9A-Z]*|[A-Z]{2,}[0-9A-Z]*)\b/i
  SOFTWARE_RE = /\bwb-[a-z0-9]+(?:-[a-z0-9]+)+\b/

  # Версия устройства в вопросе: «v.2», «v2», «v 2», «версия 3», «версии 3».
  # Кириллическая «в» берётся только с точкой («в.2»), иначе «уменьшилось в 2 раза» читалось бы
  # как версия. Две цифры максимум — больше у устройств не бывает.
  VERSION_RE = /\bv\.?\s?(\d{1,2})\b|\bв\.\s?(\d{1,2})\b|\bверси[яию][^\d]{0,3}(\d{1,2})\b/i

  # Версия в заголовке страницы корпуса: «WB-MR6C v.2 Modbus Relay Modules».
  TITLE_VERSION_SQL = "rag_document_fragments.metadata::jsonb->>'title'"

  module_function

  # Версия, о которой спрашивают, или nil.
  def detect_version(query)
    m = query.to_s.match(VERSION_RE)
    return nil unless m
    (m[1] || m[2] || m[3])&.sub(/\A0+(?=\d)/, "")
  end

  # Есть ли у этого устройства страницы запрошенной версии. Предохранитель: если версии в корпусе
  # нет (опечатка, версия прошивки, несуществующий ревизион) — не сужаем, иначе выдача опустеет.
  def version_in_corpus?(subject, version, target_id: nil, target_type: nil)
    key = "rsf_ver:#{target_type}:#{target_id}:#{subject.downcase}:#{version}"
    Discourse
      .cache
      .fetch(key, expires_in: 10.minutes) do
        sql = +<<~SQL
          SELECT 1 FROM rag_document_fragments
          WHERE (lower(metadata::jsonb->>'subject') = lower(:subject)
                 OR metadata::jsonb->'aliases' @> to_jsonb(lower(:subject)::text))
            AND metadata::jsonb->>'title' ~ :re
        SQL
        binds = { subject: subject, re: title_version_re(version) }
        if target_id && target_type
          sql << " AND target_id = :tid AND target_type = :ttype"
          binds[:tid] = target_id
          binds[:ttype] = target_type
        end
        sql << " LIMIT 1"
        DB.query_single(sql, binds).empty? ? "0" : "1"
      end == "1"
  end

  # Регулярка заголовка для версии: « v.2» и не « v.21».
  def title_version_re(version)
    " v\\.#{version}([^0-9]|$)"
  end

  # The subject a query is scoped to, or nil if it names no specific device/software.
  def detect(query)
    q = query.to_s
    if (m = q.match(SOFTWARE_RE))
      return m[0].downcase
    end
    (m = q.match(DEVICE_RE)) ? m[0].upcase : nil
  end

  # Add the subject scope to an in-flight asymmetric_similarity_search builder. Returns the subject.
  def apply(builder, query, target_id: nil, target_type: nil)
    subject = detect(query)
    return nil unless subject

    builder.where(
      "lower(rag_document_fragments.metadata::jsonb->>'subject') = lower(:rsf_subject) " \
      "OR rag_document_fragments.metadata::jsonb->'aliases' @> to_jsonb(lower(:rsf_subject)::text) " \
      "OR rag_document_fragments.metadata::jsonb->>'subject' IS NULL",
      rsf_subject: subject,
    )
    apply_version(builder, query, subject, target_id: target_id, target_type: target_type)
    subject
  end

  # Сузить выдачу до запрошенной версии устройства. Страницы без версии в заголовке (общие для
  # семейства) и общие страницы без субъекта остаются — ответ часто лежит именно там. Замер
  # 03.10.2026 на 102 пробах: правильная версия первой 36→52, чужих версий в топ-5 119→0,
  # помогло 16 пробам, помешало 0 (p=0.00003), полнота топ-10 87→90.
  def apply_version(builder, query, subject, target_id: nil, target_type: nil)
    version = detect_version(query)
    return nil unless version
    return nil unless version_in_corpus?(subject, version, target_id: target_id,
                                                           target_type: target_type)

    builder.where(
      "#{TITLE_VERSION_SQL} ~ :rsf_ver " \
      "OR #{TITLE_VERSION_SQL} !~ ' v\\.[0-9]' " \
      "OR rag_document_fragments.metadata::jsonb->>'subject' IS NULL",
      rsf_ver: title_version_re(version),
    )
    version
  end
end
