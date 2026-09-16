# frozen_string_literal: true
#
# Hard-form B2 retrieval filter: restrict RAG fragment retrieval to the device/software named in
# the query. Keys on rag_document_fragments.metadata->>'subject' (set by corpus_builder). Fragments
# with no subject (general/common pages) are ALWAYS kept, so shared docs stay reachable and an
# untagged (old) corpus is a total no-op.
module RagSubjectFilter
  DEVICE_RE   = /\bWB-?(?:M[0-9][0-9A-Z]*|[A-Z]{2,}[0-9A-Z]*)\b/i
  SOFTWARE_RE = /\bwb-[a-z0-9]+(?:-[a-z0-9]+)+\b/

  module_function

  # The subject a query is scoped to, or nil if it names no specific device/software.
  def detect(query)
    q = query.to_s
    if (m = q.match(SOFTWARE_RE))
      return m[0].downcase
    end
    (m = q.match(DEVICE_RE)) ? m[0].upcase : nil
  end

  # Add the subject scope to an in-flight asymmetric_similarity_search builder. Returns the subject.
  def apply(builder, query)
    subject = detect(query)
    return nil unless subject

    builder.where(
      "lower(rag_document_fragments.metadata::jsonb->>'subject') = lower(:rsf_subject) " \
      "OR rag_document_fragments.metadata::jsonb->'aliases' @> to_jsonb(lower(:rsf_subject)::text) " \
      "OR rag_document_fragments.metadata::jsonb->>'subject' IS NULL",
      rsf_subject: subject,
    )
    subject
  end
end
