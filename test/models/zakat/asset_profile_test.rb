require "test_helper"

class Zakat::AssetProfileTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @account = accounts(:other_asset)
  end

  def profile(**attributes)
    Zakat::AssetProfile.new(account: @account, user: @user, **attributes)
  end

  test "validates ranges for share, weight and purity" do
    assert profile(ownership_percentage: 100, gross_weight: 1, karat: 24, fineness: 1).valid?

    assert_not profile(ownership_percentage: 0).valid?
    assert_not profile(ownership_percentage: 101).valid?
    assert_not profile(metal: "gold", gross_weight: 0).valid?
    assert_not profile(metal: "gold", karat: 25).valid?
    assert_not profile(metal: "silver", fineness: BigDecimal("1.1")).valid?
    assert_not profile(metal: "gold", gross_weight: 10, non_metal_weight: 10).valid?
    assert_not profile(held_since: Date.current + 1).valid?
  end

  test "a weight too large for its column is a validation error, not a database failure" do
    gross = profile(metal: "gold", gross_weight: BigDecimal("1e13"))
    non_metal = profile(metal: "gold", non_metal_weight: BigDecimal("1e13"))

    assert_not gross.valid?
    assert_equal [ :less_than ], gross.errors.details[:gross_weight].map { |detail| detail[:error] }
    assert_not non_metal.valid?
    assert_equal [ :less_than ], non_metal.errors.details[:non_metal_weight].map { |detail| detail[:error] }
    assert profile(metal: "gold", gross_weight: BigDecimal("9999999999999.999999")).valid?
  end

  test "metal details only on account types that can hold metal" do
    assert_not Zakat::AssetProfile.new(account: accounts(:vehicle), user: @user, metal: "gold").valid?
    assert Zakat::AssetProfile.new(account: accounts(:vehicle), user: @user, purpose: "personal_use").valid?
  end

  test "cash, crypto and liabilities cannot be described" do
    %i[depository crypto loan].each do |name|
      assert_not Zakat::AssetProfile.new(account: accounts(name), user: @user, purpose: "savings").valid?, name.to_s
    end
  end

  test "a user cannot describe an account outside their reach" do
    outsider = users(:empty)

    assert_not Zakat::AssetProfile.new(account: @account, user: outsider, purpose: "savings").valid?
  end

  test "inheritance is not acquisition by the owner's own action" do
    assert_equal false, profile(acquisition_method: "inheritance").acquired_by_own_action?
    assert_equal true, profile(acquisition_method: "gift_accepted").acquired_by_own_action?
    assert_nil profile(acquisition_method: nil).acquired_by_own_action?
  end

  test "fine weight uses karat over 24 or silver fineness" do
    assert_equal BigDecimal("0.875"), profile(metal: "gold", karat: 21).purity_fraction
    assert_equal BigDecimal("0.925"), profile(metal: "silver", fineness: BigDecimal("0.925")).purity_fraction
  end

  def gold(weight, karat, share = 100)
    profile(metal: "gold", metal_form: "bullion", gross_weight: BigDecimal(weight), karat: BigDecimal(karat), ownership_percentage: BigDecimal(share)).fine_weight
  end

  test "gold fine weight is exact where karat over 24 does not terminate" do
    assert_equal BigDecimal("20"), gold("24", "20")
    assert_equal BigDecimal("20"), gold("48", "20", "50")
    assert_equal BigDecimal("20.5"), gold("24.6", "20")
    assert_equal BigDecimal("35"), gold("40", "21")
    assert_equal BigDecimal("20.0025"), gold("26.67", "18")
    assert_equal BigDecimal("40"), gold("40", "24")
  end

  test "gold just below nisab stays below it" do
    assert_operator gold("23.99", "20"), :<, 20
    assert_operator gold("21.8181", "22"), :<, 20
    assert_operator gold("48", "20", "49.9999"), :<, 20
  end

  test "silver fine weight is weight times fineness times share, as before" do
    silver = profile(metal: "silver", metal_form: "bullion", gross_weight: BigDecimal("300"), fineness: BigDecimal("0.925"), ownership_percentage: BigDecimal("75"))

    assert_equal BigDecimal("208.125"), silver.fine_weight
    assert_equal silver.metal_weight * silver.purity_fraction * silver.ownership_fraction, silver.fine_weight
  end

  test "fine weight is nil while weight, purity or share is missing" do
    assert_nil profile(metal: "gold", metal_form: "bullion", gross_weight: 10, ownership_percentage: 100).fine_weight
    assert_nil profile(metal: "gold", metal_form: "bullion", karat: 24, ownership_percentage: 100).fine_weight
    assert_nil profile(metal: "gold", metal_form: "bullion", gross_weight: 10, karat: 24).fine_weight
    assert_nil profile(metal: "silver", metal_form: "bullion", gross_weight: 10, ownership_percentage: 100).fine_weight
  end
end
