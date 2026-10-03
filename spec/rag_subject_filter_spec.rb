# frozen_string_literal: true
require "rails_helper"

describe RagSubjectFilter do
  # Собирает условия, которые фильтр навешивает на построитель запроса, чтобы их можно было
  # применить к обычной выборке и проверить, какие фрагменты выживают — без эмбеддингов.
  class FakeBuilder
    attr_reader :conditions
    def initialize
      @conditions = []
    end

    def where(sql, binds = {})
      @conditions << [sql, binds]
      self
    end
  end

  describe ".detect_version" do
    it "узнаёт версию в обычных формах" do
      expect(described_class.detect_version("WB-MR6C v.2 напряжение питания")).to eq("2")
      expect(described_class.detect_version("какой ток у WB-MR6C v3")).to eq("3")
      expect(described_class.detect_version("WB-MSW v 4 датчики")).to eq("4")
      expect(described_class.detect_version("WB-MWAC версия 2 входы")).to eq("2")
      expect(described_class.detect_version("WB-MWAC версии 2")).to eq("2")
      expect(described_class.detect_version("WB-MGE в.3 характеристики")).to eq("3")
    end

    it "не выдумывает версию там, где её нет" do
      expect(described_class.detect_version("WB-MR6C напряжение питания")).to be_nil
      expect(described_class.detect_version("потребление упало в 2 раза")).to be_nil
      expect(described_class.detect_version("сколько стоит 2 модуля")).to be_nil
      expect(described_class.detect_version("")).to be_nil
    end
  end

  describe "сужение выдачи по версии" do
    fab!(:agent) { Fabricate(:ai_agent) }
    fab!(:upload)

    def frag(title, subject, text = "характеристики: напряжение питания 12 В")
      RagDocumentFragment.create!(
        fragment: text,
        upload: upload,
        target: agent,
        fragment_number: RagDocumentFragment.count + 1,
        metadata: { "title" => title, "subject" => subject, "url" => "u#{title}" }.to_json,
      )
    end

    let!(:v2) { frag("WB-MR6C v.2 Modbus Relay Modules", "WB-MR6C") }
    let!(:v3) { frag("WB-MR6C v.3 Modbus Relay Modules", "WB-MR6C") }
    let!(:v21) { frag("WB-MR6C v.21 Modbus Relay Modules", "WB-MR6C") }
    let!(:nover) { frag("WB-MR6C/NC Modbus Relay Modules", "WB-MR6C") }
    let!(:general) { frag("Общая страница про Modbus", nil) }
    let!(:other) { frag("WB-MWAC v.2 Water", "WB-MWAC") }

    before { Discourse.cache.clear if Discourse.cache.respond_to?(:clear) }

    # Применяет собранные условия к выборке фрагментов.
    def survivors(query)
      builder = FakeBuilder.new
      described_class.apply(builder, query, target_id: agent.id, target_type: "AiAgent")
      scope = RagDocumentFragment.where(target: agent)
      builder.conditions.each { |sql, binds| scope = scope.where(sql, binds) }
      scope.to_a
    end

    it "оставляет запрошенную версию, страницы без версии и общие" do
      kept = survivors("WB-MR6C v.2 напряжение питания")
      expect(kept).to include(v2, nover, general)
      expect(kept).not_to include(v3, v21, other)
    end

    it "не путает v.2 и v.21" do
      kept = survivors("WB-MR6C v.21 напряжение питания")
      expect(kept).to include(v21)
      expect(kept).not_to include(v2, v3)
    end

    it "без версии в вопросе семейство остаётся целиком" do
      kept = survivors("WB-MR6C напряжение питания")
      expect(kept).to include(v2, v3, v21, nover, general)
      expect(kept).not_to include(other)
    end

    it "предохранитель: версии нет в корпусе — не сужаем" do
      kept = survivors("WB-MR6C v.9 напряжение питания")
      expect(kept).to include(v2, v3, v21, nover, general)
    end

    it "версия учитывается только внутри своего устройства" do
      kept = survivors("WB-MWAC v.2 входы")
      expect(kept).to include(other, general)
      expect(kept).not_to include(v2, v3, nover)
    end

    it "возвращает найденные устройство и версию" do
      builder = FakeBuilder.new
      expect(described_class.apply(builder, "WB-MR6C v.2 ток", target_id: agent.id,
                                                              target_type: "AiAgent")).to eq("WB-MR6C")
      expect(described_class.detect_version("WB-MR6C v.2 ток")).to eq("2")
    end
  end
end
