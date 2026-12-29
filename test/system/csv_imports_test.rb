require "application_system_test_case"

class CsvImportsTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    @account = accounts(:asset_account)
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :inline
    sign_in_as(@user)
  end

  teardown do
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  test "uploading a non-CSV file shows a validation error on the upload form" do
    fixture_path = Rails.root.join("tmp/test_import_not_csv.xls")
    File.binwrite(fixture_path, "\xFF\xFE\x00binary\x80".b)

    visit new_account_csv_import_path(@account)
    attach_file "csv_import_file", fixture_path.to_s
    click_button "Upload"

    assert_selector ".error-panel li", text: "File must be a CSV file (.csv)"
    assert_equal 0, Csv::Import.where(account: @account).count
  ensure
    File.delete(fixture_path) if fixture_path && File.exist?(fixture_path)
  end

  test "uploading a binary file renamed to .csv shows an unreadable-text error on the upload form" do
    fixture_path = Rails.root.join("tmp/test_import_renamed.csv")
    File.binwrite(fixture_path, "\xFF\xFE\x00binary\x80".b)

    visit new_account_csv_import_path(@account)
    attach_file "csv_import_file", fixture_path.to_s
    click_button "Upload"

    assert_text "File is not readable as UTF-8 text"
  ensure
    File.delete(fixture_path) if fixture_path && File.exist?(fixture_path)
  end

  test "upload, map columns, parse and import a CSV end-to-end" do
    fixture_path = Rails.root.join("tmp/test_import.csv")
    File.write(fixture_path, <<~CSV)
      Date,Description,Amount,Id
      2026-01-15,Coffee Shop,-4.75,1001
      2026-01-16,Refund Issued,12.00,1002
    CSV

    visit account_transactions_path(@account)
    click_link "Import CSV"

    assert_text "CSV Imports"
    click_link "Upload a CSV"

    attach_file "csv_import_file", fixture_path.to_s
    click_button "Upload"

    assert_text "Map columns"

    select "Date", from: "csv_import_column_mappings_date_column"
    check "Description"
    select "Amount", from: "csv_import_column_mappings_amount_column"
    select "Id", from: "csv_import_column_mappings_id_column"
    click_button "Save mapping"

    assert_text "Step 3: Confirm and import"
    assert_text "Coffee Shop"
    assert_selector "th", text: "Transaction id"
    assert_selector "td", text: "1001"
    click_button "Parse and import these rows"
    assert_text "Parse and import enqueued"

    visit account_transactions_path(@account)
    assert_text "Coffee Shop"
    assert_text "Refund Issued"
    assert_equal %w[ 1001 1002 ], @account.csv_imports.sole.transactions.order(:row_index).pluck(:remote_id)
  ensure
    File.delete(fixture_path) if defined?(fixture_path) && File.exist?(fixture_path)
  end

  test "an imported refund shows the Refund type against the merchant's expense account" do
    csv_import = Csv::Import.new(user: @user, account: @account, state: "parsed")
    csv_import.file.attach(io: StringIO.new("Date,Description,Amount\n"), filename: "stub.csv", content_type: "text/csv")
    csv_import.save!
    csv_import.transactions.create!(row_index: 0, transacted_at: 2.days.ago, description: "Sample Store", amount_minor: -2500, synced_at: Time.current)
    csv_import.transactions.create!(row_index: 1, transacted_at: 1.day.ago, description: "Sample Store", amount_minor: 662, synced_at: Time.current)
    Csv::ImportTransactionsJob.perform_now(csv_import.id)

    visit account_transactions_path(@account)
    assert_selector ".row.show", text: "Sample Store", count: 2
    assert_selector ".row.show", text: /↑ Refund.*Sample Store/m, count: 1
    assert_equal 1, @user.accounts.where(name: "Sample Store").count
  end

  test "imports an export with blank lines above the header and a prose footer below the data" do
    fixture_path = Rails.root.join("tmp/test_import_with_footer.csv")
    File.write(fixture_path, <<~CSV)
      \uFEFF

      Run Date,Action,Amount ($)
      01/16/2026,Sample Vendor payment,"-18.35"
      01/15/2026,Test Bank deposit,1040.00

      The data in this spreadsheet is provided for informational purposes only
      "and is not intended as advice, an offer, or a solicitation."

      Date downloaded 01/31/2026 09:41 am
    CSV

    visit new_account_csv_import_path(@account)
    attach_file "csv_import_file", fixture_path.to_s
    click_button "Upload"

    assert_text "Map columns"
    select "Run Date", from: "csv_import_column_mappings_date_column"
    fill_in "csv_import_column_mappings_date_format", with: "%m/%d/%Y"
    check "Action"
    select "Amount ($)", from: "csv_import_column_mappings_amount_column"
    click_button "Save mapping"

    assert_text "Step 3: Confirm and import"
    assert_text "Sample Vendor payment"
    assert_no_text "Date downloaded"
    click_button "Parse and import these rows"
    assert_text "Parse and import enqueued"

    visit account_transactions_path(@account)
    assert_text "Sample Vendor payment"
    assert_text "Test Bank deposit"
    assert_equal 2, @account.csv_imports.sole.transactions.count
  ensure
    File.delete(fixture_path) if defined?(fixture_path) && File.exist?(fixture_path)
  end

  test "dropping a CSV onto the upload form fills the file field" do
    visit new_account_csv_import_path(@account)

    drop_file_on_zone(name: "statement.csv", type: "text/csv", content: "Date,Description,Amount\n2026-01-15,Sample Vendor,-4.75\n")

    assert_no_selector ".file-drop__status", text: "not a .csv"
    assert_equal 1, page.evaluate_script("document.getElementById('csv_import_file').files.length")

    click_button "Upload"
    assert_text "Map columns"
  end

  test "dropping a non-CSV file onto the upload form is rejected and clears an earlier selection" do
    visit new_account_csv_import_path(@account)
    drop_file_on_zone(name: "statement.csv", type: "text/csv", content: "Date,Description,Amount\n")
    assert_equal 1, page.evaluate_script("document.getElementById('csv_import_file').files.length")

    drop_file_on_zone(name: "notes.txt", type: "text/plain", content: "hello")

    assert_selector ".file-drop__status", text: "notes.txt is not a .csv file."
    assert_equal 0, page.evaluate_script("document.getElementById('csv_import_file').files.length")
  end

  test "dropping several files onto the upload form is rejected" do
    visit new_account_csv_import_path(@account)

    drop_files_on_zone([
      { name: "one.csv", type: "text/csv", content: "a" },
      { name: "two.csv", type: "text/csv", content: "b" }
    ])

    assert_selector ".file-drop__status", text: "Drop a single .csv file."
    assert_equal 0, page.evaluate_script("document.getElementById('csv_import_file').files.length")
  end

  test "dropping an Excel workbook onto the upload form is rejected" do
    visit new_account_csv_import_path(@account)

    drop_file_on_zone(name: "workbook.xls", type: "application/vnd.ms-excel", content: "binary")

    assert_selector ".file-drop__status", text: "workbook.xls is not a .csv file."
    assert_equal 0, page.evaluate_script("document.getElementById('csv_import_file').files.length")
  end

  test "a preview error shows as error text on the show and confirm pages" do
    csv_import = Csv::Import.new(
      user: @user,
      account: @account,
      state: "mapped",
      column_mappings: {
        "date_column" => "Date",
        "amount_mode" => "signed",
        "amount_column" => "Amount",
        "description_columns" => [ "Description" ]
      }
    )
    csv_import.file.attach(
      io: StringIO.new("Date,Description,Amount\nnot a date,Sample Vendor,-1.00\n"),
      filename: "test.csv",
      content_type: "text/csv"
    )
    csv_import.save!

    visit account_csv_import_path(@account, csv_import)
    assert_selector "p.text-error", text: "Preview error"

    visit confirm_account_csv_import_path(@account, csv_import)
    assert_selector "p.text-error", text: "Preview error"
  end

  test "an import's error shows as error text beside its state in the imports list" do
    csv_import = Csv::Import.new(user: @user, account: @account, state: "failed", error: "Sample parse failure")
    csv_import.file.attach(io: StringIO.new("Date,Description,Amount\n"), filename: "test.csv", content_type: "text/csv")
    csv_import.save!

    visit account_csv_imports_path(@account)

    within("tr", text: "test.csv") do
      assert_selector "span.text-error", text: "Sample parse failure"
    end
  end

  private

    # Capybara cannot drag a file in from the operating system, so synthesize the
    # drop event the browser would dispatch with the file already attached.
    def drop_file_on_zone(name:, type:, content:)
      drop_files_on_zone([ { name: name, type: type, content: content } ])
    end

    def drop_files_on_zone(files)
      page.execute_script(<<~JS, files.map { |file| file.transform_keys(&:to_s) })
        const [files] = arguments
        const transfer = new DataTransfer()
        for (const { name, type, content } of files) transfer.items.add(new File([content], name, { type }))
        const event = new DragEvent("drop", { bubbles: true, cancelable: true, dataTransfer: transfer })
        document.querySelector(".file-drop").dispatchEvent(event)
      JS
    end
end
