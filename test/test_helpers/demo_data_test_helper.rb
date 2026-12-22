require Rails.root.join("lib/dev/demo_data").to_s

module DemoDataTestHelper
  # DemoData refuses every environment but development, the test one included.
  def seed_demo_data(**options)
    Rails.stub(:env, "development".inquiry) { DemoData.seed(**options) }
  end
end
