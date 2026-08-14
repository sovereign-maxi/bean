defmodule Bean.InvoiceTest do
  use ExUnit.Case, async: true

  alias Bean.Invoice

  @now ~U[2025-01-15 12:00:00Z]
  @expires ~U[2025-01-15 13:00:00Z]

  defp new_invoice(overrides \\ %{}) do
    attrs =
      Map.merge(
        %{
          id: "inv_1",
          amount: 50_000,
          purpose: :deposit,
          expires_at: @expires,
          created_at: @now
        },
        overrides
      )

    {:ok, invoice} = Invoice.new(attrs)
    invoice
  end

  describe "new/1" do
    test "creates pending invoice" do
      invoice = new_invoice()
      assert invoice.state == :pending
      assert invoice.amount == 50_000
      assert invoice.purpose == :deposit
      assert invoice.paid_at == nil
    end

    test "accepts optional fields" do
      invoice = new_invoice(%{reference_id: "ref_1", metadata: %{memo: "test"}})
      assert invoice.reference_id == "ref_1"
      assert invoice.metadata == %{memo: "test"}
    end

    test "rejects missing amount" do
      assert {:error, :amount_required} =
               Invoice.new(%{id: "x", purpose: :deposit, expires_at: @expires, created_at: @now})
    end

    test "rejects invalid amount" do
      assert {:error, :invalid_amount} =
               Invoice.new(%{
                 id: "x",
                 amount: -1,
                 purpose: :deposit,
                 expires_at: @expires,
                 created_at: @now
               })
    end

    test "rejects zero amount" do
      assert {:error, :invalid_amount} =
               Invoice.new(%{
                 id: "x",
                 amount: 0,
                 purpose: :deposit,
                 expires_at: @expires,
                 created_at: @now
               })
    end

    test "rejects missing purpose" do
      assert {:error, :purpose_required} =
               Invoice.new(%{id: "x", amount: 1000, expires_at: @expires, created_at: @now})
    end

    test "rejects amount exceeding maximum" do
      assert {:error, :amount_exceeds_maximum} =
               Invoice.new(%{
                 id: "x",
                 amount: 2_100_000_000_000_001,
                 purpose: :deposit,
                 expires_at: @expires,
                 created_at: @now
               })
    end
  end

  describe "mark_paid/2" do
    test "transitions pending to paid" do
      invoice = new_invoice()
      paid_at = ~U[2025-01-15 12:30:00Z]
      {:ok, paid} = Invoice.mark_paid(invoice, paid_at)

      assert paid.state == :paid
      assert paid.paid_at == paid_at
    end

    test "rejects transition from expired" do
      invoice = new_invoice()
      {:ok, expired} = Invoice.expire(invoice)

      assert {:error, {:invalid_transition, :expired, :paid}} = Invoice.mark_paid(expired, @now)
    end

    test "rejects transition from paid" do
      invoice = new_invoice()
      {:ok, paid} = Invoice.mark_paid(invoice, @now)

      assert {:error, {:invalid_transition, :paid, :paid}} = Invoice.mark_paid(paid, @now)
    end

    test "refuses payment after expiry" do
      invoice = new_invoice()
      past_expiry = ~U[2025-01-15 13:00:01Z]

      assert {:error, :invoice_expired} = Invoice.mark_paid(invoice, past_expiry)
    end

    test "accepts payment exactly at the deadline" do
      invoice = new_invoice()
      {:ok, paid} = Invoice.mark_paid(invoice, @expires)
      assert paid.state == :paid
    end
  end

  describe "expire/1" do
    test "transitions pending to expired" do
      invoice = new_invoice()
      {:ok, expired} = Invoice.expire(invoice)

      assert expired.state == :expired
    end

    test "rejects transition from paid" do
      invoice = new_invoice()
      {:ok, paid} = Invoice.mark_paid(invoice, @now)

      assert {:error, {:invalid_transition, :paid, :expired}} = Invoice.expire(paid)
    end
  end

  describe "expired?/2" do
    test "returns false before expiry" do
      invoice = new_invoice()
      refute Invoice.expired?(invoice, @now)
    end

    test "returns true after expiry" do
      invoice = new_invoice()
      after_expiry = ~U[2025-01-15 14:00:00Z]
      assert Invoice.expired?(invoice, after_expiry)
    end

    test "returns false for paid invoices" do
      invoice = new_invoice()
      {:ok, paid} = Invoice.mark_paid(invoice, @now)
      after_expiry = ~U[2025-01-15 14:00:00Z]
      refute Invoice.expired?(paid, after_expiry)
    end

    test "returns false for expired invoices" do
      invoice = new_invoice()
      {:ok, expired} = Invoice.expire(invoice)
      after_expiry = ~U[2025-01-15 14:00:00Z]
      refute Invoice.expired?(expired, after_expiry)
    end
  end

  describe "terminal?/1" do
    test "pending is not terminal" do
      refute Invoice.terminal?(new_invoice())
    end

    test "paid is terminal" do
      {:ok, paid} = Invoice.mark_paid(new_invoice(), @now)
      assert Invoice.terminal?(paid)
    end

    test "expired is terminal" do
      {:ok, expired} = Invoice.expire(new_invoice())
      assert Invoice.terminal?(expired)
    end
  end

  describe "time_until_expiry/2" do
    test "returns seconds remaining" do
      invoice = new_invoice()
      assert Invoice.time_until_expiry(invoice, @now) == 3600
    end

    test "returns :expired when past" do
      invoice = new_invoice()
      assert Invoice.time_until_expiry(invoice, ~U[2025-01-15 14:00:00Z]) == :expired
    end
  end
end
