# name: wb-rag-subject-filter
# about: Scope Discourse-AI RAG retrieval to the device or software named in the query (hard-form B2 subject filter). See README.
# version: 1.2.0
# authors: Wiren Board
# required_version: 2.7.0
# url: https://wiki.wirenboard.com

require_relative "lib/rag_subject_filter"

after_initialize do
  # search() stashes the query so the similarity-search builder can see it; cleared in ensure.
  RagDocumentFragment.singleton_class.prepend(
    Module.new do
      def search(target_id:, target_type:, query:, filenames: nil, limit: 10)
        Thread.current[:rsf_query] = query
        Thread.current[:rsf_target] = [target_id, target_type]
        super
      ensure
        Thread.current[:rsf_query] = nil
        Thread.current[:rsf_target] = nil
      end
    end,
  )

  # Wrap the yielded builder: run the original join block, then add the subject scope.
  # Only fires when :rsf_query is set (i.e. inside RagDocumentFragment.search) — post/topic
  # embedding searches leave it nil, so they are never touched.
  DiscourseAi::Embeddings::Schema.prepend(
    Module.new do
      def asymmetric_similarity_search(embedding, limit:, offset:, &blk)
        q = Thread.current[:rsf_query]
        return super unless q

        wrapped =
          proc do |builder|
            blk.call(builder) if blk
            tid, ttype = Thread.current[:rsf_target]
            ::RagSubjectFilter.apply(builder, q, target_id: tid, target_type: ttype)
          end
        super(embedding, limit: limit, offset: offset, &wrapped)
      end
    end,
  )

  Rails.logger.info("wb-rag-subject-filter loaded: RAG retrieval now device-scoped by query subject")
end
