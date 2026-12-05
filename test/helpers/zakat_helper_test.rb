require "test_helper"

class ZakatHelperTest < ActionView::TestCase
  test "policy and calendar ids are shown as translated labels" do
    assert_equal I18n.t("zakat.policies.hanbali-limited"), zakat_policy_label("hanbali-limited")
    assert_equal I18n.t("zakat.calendar_methods.islamic-tabular-civil"), zakat_calendar_label("islamic-tabular-civil")
    assert_equal I18n.t("zakat.policies.unknown"), zakat_policy_label("not-a-policy")
    assert_equal I18n.t("zakat.calendar_methods.unknown"), zakat_calendar_label("not-a-calendar")
  end

  def snapshot_with(lines, completeness:, any_due: false)
    { "lines" => lines, "completeness" => completeness, "totals" => { "any_due" => any_due }, "metal_set" => {}, "policy" => {} }
  end

  test "the verdict separates due, no Zakat due, incomplete and deferred" do
    assert_equal "due", zakat_verdict(snapshot_with([ { "status" => "CALCULATED_DUE" } ], completeness: "COMPLETE_FOR_SUPPORTED_SCOPE", any_due: true))
    assert_equal "no_zakat_due", zakat_verdict(snapshot_with([ { "status" => "BELOW_NISAB" } ], completeness: "COMPLETE_FOR_SUPPORTED_SCOPE"))
    assert_equal "incomplete", zakat_verdict(snapshot_with([ { "status" => "NEEDS_CLASSIFICATION" }, { "status" => "DEFERRED_POLICY" } ], completeness: "BLOCKED_FOR_AFFECTED_GROUPS"))
    assert_equal "deferred", zakat_verdict(snapshot_with([ { "status" => "DEFERRED_POLICY" } ], completeness: "PARTIAL_WITH_DEFERRED_ITEMS"))
    assert_equal "incomplete", zakat_verdict(snapshot_with([], completeness: "COMPLETE_FOR_SUPPORTED_SCOPE"))
  end

  test "the metal summary reads nisab, totals and hawl from the snapshot without recalculating" do
    line = { "name" => "Coins", "group" => "G1", "status" => "CALCULATED_DUE", "declaration" => { "metal" => "gold" },
             "calculation" => { "classical_quantity" => "40.0", "classical_unit" => "mithqal", "nisab_fraction" => "2.0" } }
    snapshot = snapshot_with([ line, { "group" => nil, "status" => "DEFERRED_POLICY" } ], completeness: "COMPLETE_FOR_SUPPORTED_SCOPE", any_due: true)
    snapshot["policy"] = { "gold_nisab_mithqal" => "20.0", "silver_nisab_dirham" => "200.0" }
    snapshot["metal_set"] = { "combined_fraction" => "2.0", "hawl_start_on" => "2025-06-01" }

    summary = zakat_metal_summary(snapshot)

    assert_equal BigDecimal("40"), summary[:totals]["gold"]["quantity"]
    assert_equal "met", summary[:nisab_state]
    assert_equal "met", summary[:hawl_state]
    assert_equal [ line ], summary[:lines]
    assert_nil zakat_metal_summary(snapshot_with([ { "group" => nil, "status" => "DEFERRED_POLICY" } ], completeness: "PARTIAL_WITH_DEFERRED_ITEMS"))
  end

  test "below nisab makes the hawl not applicable" do
    line = { "group" => "G1", "status" => "BELOW_NISAB", "declaration" => { "metal" => "silver" },
             "calculation" => { "classical_quantity" => "100.0", "classical_unit" => "dirham" } }
    snapshot = snapshot_with([ line ], completeness: "COMPLETE_FOR_SUPPORTED_SCOPE")
    snapshot["metal_set"] = { "combined_fraction" => "0.5" }

    summary = zakat_metal_summary(snapshot)
    assert_equal "not_met", summary[:nisab_state]
    assert_equal "not_applicable", summary[:hawl_state]
  end

  test "a line's hawl names its calendar without the internal method id" do
    hawl = Zakat::Hawl.period_from(Date.new(2026, 6, 1)).to_snapshot
    line = { "name" => "Gold coins", "account_type" => "OtherAsset", "group" => "G1", "status" => "NOT_DUE_YET",
             "reason" => "hawl_incomplete", "calculation" => { "hawl" => hawl } }

    html = render(partial: "zakat/line", locals: { line: line })

    assert_includes html, I18n.t("zakat.calendar_methods.islamic-tabular-civil")
    assert_not_includes html, "islamic-tabular-civil"
  end
end
