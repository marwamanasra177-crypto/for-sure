require "test_helper"

class ZakatControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    enable_preview!(@user)
  end

  def enable_preview!(user, enabled: true)
    user.update!(preferences: (user.preferences || {}).merge("preview_features_enabled" => enabled))
  end

  test "redirects users without preview access" do
    enable_preview!(@user, enabled: false)

    get zakat_url

    assert_redirected_to root_path
    assert_match(/preview/i, flash[:alert])
  end

  test "renders the assessment of existing accounts without any AI credentials" do
    get zakat_url

    assert_response :success
    assert_select "h2", text: I18n.t("zakat.result.summary_heading")
    assert_includes response.body, accounts(:depository).name
    assert_includes response.body, I18n.t("zakat.reasons.fiat_cash")
    assert_includes response.body, I18n.t("zakat.result.disclaimer")
  end

  test "offers a visible way to add an asset and to describe a describable one" do
    get zakat_url

    assert_response :success
    assert_select "a[href='#{new_other_asset_path(return_to: zakat_path)}'][data-turbo-frame='modal']", text: /#{I18n.t("zakat.show.add_asset")}/
    assert_select "a[href='#{edit_zakat_asset_profile_path(accounts(:other_asset))}']", text: /#{I18n.t("zakat.result.add_details")}/
  end

  test "with nothing payable and deferred items it never says no Zakat is due" do
    get zakat_url

    assert_response :success
    assert_includes response.body, I18n.t("zakat.result.amount.incomplete")
    assert_not_includes response.body, I18n.t("zakat.result.amount.no_zakat_due")
    assert_not_includes response.body, I18n.t("zakat.verdicts.no_zakat_due.label")
  end

  test "fictitious savings gold: the page shows nisab, hawl, the breakdown and the amount due" do
    travel_to Date.new(2026, 12, 5) do
      coins = @user.family.accounts.create!(owner: @user, name: "Test gold coins (fictitious)", balance: 1, currency: "USD", accountable: OtherAsset.new)
      Zakat::AssetProfile.create!(account: coins, user: @user, purpose: "savings", metal: "gold", metal_form: "coins", gross_weight: "40",
                                  non_metal_weight: "0", weight_unit: "classical", karat: 24, ownership_percentage: 100, held_since: Date.new(2025, 6, 1))
      # Recorded debt would defer metal (no debt policy); this scenario has none.
      @user.family.accounts.where(classification: "liability").update_all(balance: 0)
      Balance.where(account: @user.family.accounts.where(classification: "liability")).delete_all

      get zakat_url

      assert_response :success
      assert_includes response.body, I18n.t("zakat.verdicts.due.label")
      assert_includes response.body, I18n.t("zakat.metal_summary.heading")
      assert_includes response.body, "Test gold coins (fictitious)"
      assert_includes response.body, "1 mithqal"
      assert_includes response.body, I18n.t("zakat.metal_summary.fraction", percentage: "200")
    end
  end

  test "personal jewelry and gram weights are explained, never shown as a missing translation" do
    ring = @user.family.accounts.create!(owner: @user, name: "Wedding set", balance: 1, currency: "USD", accountable: OtherAsset.new)
    Zakat::AssetProfile.create!(account: ring, user: @user, purpose: "personal_use", metal: "gold", metal_form: "jewelry", gross_weight: "30",
                                non_metal_weight: "0", weight_unit: "gram", karat: 21, ownership_percentage: 100)
    bar = @user.family.accounts.create!(owner: @user, name: "Gold bar", balance: 1, currency: "USD", accountable: OtherAsset.new)
    Zakat::AssetProfile.create!(account: bar, user: @user, purpose: "savings", metal: "gold", metal_form: "bullion", gross_weight: "100",
                                weight_unit: "gram", karat: 24, ownership_percentage: 100, held_since: Date.new(2025, 6, 1))

    get zakat_url

    assert_response :success
    assert_select ".translation_missing", count: 0
    assert_includes response.body, ERB::Util.html_escape(I18n.t("zakat.reasons.permissible_use_or_lending"))
    assert_includes response.body, ERB::Util.html_escape(I18n.t("zakat.reasons.gram_conversion_missing"))
  end

  test "a metal lot with missing facts names exactly what is still needed, and a metal-like name is hinted" do
    coins = @user.family.accounts.create!(owner: @user, name: "Gold coins", balance: 1, currency: "USD", accountable: OtherAsset.new)
    # Fineness is the silver field; gold purity is its karat.
    Zakat::AssetProfile.create!(account: coins, user: @user, purpose: "savings", metal: "gold", metal_form: "coins", gross_weight: "40",
                                weight_unit: "classical", fineness: "0.999", ownership_percentage: 100, held_since: Date.new(2025, 6, 1))
    @user.family.accounts.create!(owner: @user, name: "Gold bar", balance: 1, currency: "USD", accountable: OtherAsset.new)

    get zakat_url

    assert_response :success
    assert_includes response.body, ERB::Util.html_escape(I18n.t("zakat.result.missing_fields", fields: I18n.t("zakat.missing_fields.purity_gold")))
    assert_includes response.body, ERB::Util.html_escape(I18n.t("zakat.result.metal_hint"))
  end

  test "debt that blocks the metal result is named, even in a disabled account" do
    travel_to Date.new(2026, 12, 5) do
      coins = @user.family.accounts.create!(owner: @user, name: "Gold coins", balance: 1, currency: "USD", accountable: OtherAsset.new)
      Zakat::AssetProfile.create!(account: coins, user: @user, purpose: "savings", metal: "gold", metal_form: "coins", gross_weight: "40",
                                  non_metal_weight: "0", weight_unit: "classical", karat: 24, ownership_percentage: 100, held_since: Date.new(2025, 6, 1))
      @user.family.accounts.where(classification: "liability").update_all(balance: 0)
      Balance.where(account: @user.family.accounts.where(classification: "liability")).delete_all
      card = @user.family.accounts.create!(owner: @user, name: "Closed store card", balance: 250, currency: "USD", accountable: CreditCard.new)
      card.update_column(:status, "disabled")

      get zakat_url

      assert_response :success
      assert_includes response.body, I18n.t("zakat.result.debt_sources_heading")
      assert_includes response.body, "Closed store card"
      assert_includes response.body, I18n.t("zakat.result.debt_kinds.disabled")
      assert_not_includes response.body, I18n.t("zakat.result.debts_none")
    end
  end

  test "debt owed during the hawl is named without showing today's balance as its amount" do
    travel_to Date.new(2026, 12, 5) do
      coins = @user.family.accounts.create!(owner: @user, name: "Gold coins", balance: 1, currency: "USD", accountable: OtherAsset.new)
      Zakat::AssetProfile.create!(account: coins, user: @user, purpose: "savings", metal: "gold", metal_form: "coins", gross_weight: "40",
                                  non_metal_weight: "0", weight_unit: "classical", karat: 24, ownership_percentage: 100, held_since: Date.new(2025, 6, 1))
      @user.family.accounts.where(classification: "liability").update_all(balance: 0)
      Balance.where(account: @user.family.accounts.where(classification: "liability")).delete_all
      card = @user.family.accounts.create!(owner: @user, name: "Paid store card", balance: 0, currency: "USD", accountable: CreditCard.new)
      card.balances.create!(date: Date.new(2025, 7, 1), balance: 300, currency: "USD")

      get zakat_url

      assert_response :success
      past = I18n.t("zakat.result.debt_kinds.past_balance", date: I18n.l(Date.new(2025, 6, 1), format: :long))
      source = css_select("li").find { |li| li.text.include?("Paid store card") && li.text.include?(past) }
      assert source, "the paid-off card is listed as a source of blocking debt"
      assert_not_includes source.text, Money.new(BigDecimal("0"), "USD").format
    end
  end

  test "debt is still listed when the metal result is blocked for another reason" do
    travel_to Date.new(2026, 12, 5) do
      @user.family.accounts.where(classification: "liability").update_all(balance: 0)
      Balance.where(account: @user.family.accounts.where(classification: "liability")).delete_all
      bar = @user.family.accounts.create!(owner: @user, name: "Gram bar", balance: 1, currency: "USD", accountable: OtherAsset.new)
      Zakat::AssetProfile.create!(account: bar, user: @user, purpose: "savings", metal: "gold", metal_form: "bullion", gross_weight: "100",
                                  weight_unit: "gram", karat: 24, ownership_percentage: 100, held_since: Date.new(2025, 6, 1))
      card = @user.family.accounts.create!(owner: @user, name: "Closed store card", balance: 250, currency: "USD", accountable: CreditCard.new)
      card.update_column(:status, "disabled")

      get zakat_url

      assert_response :success
      assert_includes response.body, "Closed store card"
      assert_includes response.body, I18n.t("zakat.result.debt_sources_other_heading")
      assert_not_includes response.body, I18n.t("zakat.result.debt_sources_heading")
      assert_not_includes response.body, I18n.t("zakat.result.debts_none")
    end
  end

  test "an assessment saved before debt sources were recorded still renders" do
    assessment = Zakat::Assessment.record!(user: @user)
    Zakat::Assessment.where(id: assessment.id).update_all(snapshot: assessment.snapshot.except("debt_sources"))

    get zakat_assessment_url(assessment)

    assert_response :success
    assert_select ".translation_missing", count: 0
  end

  test "an assessment waiting on details is labelled incomplete, never zero" do
    get zakat_url

    assert_response :success
    assert_includes response.body, I18n.t("zakat.verdicts.incomplete.label")
    assert_not_includes response.body, I18n.t("zakat.verdicts.no_zakat_due.label")
    assert_not_includes response.body, I18n.t("zakat.verdicts.due.label")
  end

  test "calculation details and policy sources stay on the page, collapsed" do
    get zakat_url

    assert_response :success
    assert_select "details:not([open]) summary", text: /#{I18n.t("zakat.result.details_toggle")}/
    assert_select "details:not([open]) summary", text: /#{I18n.t("zakat.result.policy_heading")}/
    assert_includes response.body, I18n.t("zakat.result.disclaimer_short")
    Zakat::Policy::SOURCES.each_value { |source| assert_select "a[href='#{source["url"]}']" }
  end

  test "the nav shows Zakat only to preview users" do
    get root_url
    assert_select "a[href='#{zakat_path}']"

    enable_preview!(@user, enabled: false)
    get root_url
    assert_select "a[href='#{zakat_path}']", count: 0
  end
end
