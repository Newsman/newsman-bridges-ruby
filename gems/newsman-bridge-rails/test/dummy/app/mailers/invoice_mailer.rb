# frozen_string_literal: true

class InvoiceMailer < ActionMailer::Base
  self.newsman_settings = { list_id: 2000, account_id: "smtp-2" }
  default from: "billing@example.org"

  def invoice
    mail(to: "john@example.org", subject: "Invoice", body: "Your invoice.")
  end
end
