# frozen_string_literal: true

class OrderMailer < ActionMailer::Base
  default from: "My Shop <shop@example.org>"

  def confirmation
    attachments["invoice.txt"] = "Invoice 1042"
    mail(to: "John <john@example.org>", cc: "ana@example.org", bcc: "audit@example.org",
         reply_to: "help@example.org", subject: "Your order") do |format|
      format.text { render plain: "Thank you." }
      format.html { render html: "<p>Thank you.</p>".html_safe }
    end
  end

  def other_list
    mail(to: "john@example.org", subject: "Hello", body: "Hello.", delivery_method_options: { list_id: 3000 })
  end
end
