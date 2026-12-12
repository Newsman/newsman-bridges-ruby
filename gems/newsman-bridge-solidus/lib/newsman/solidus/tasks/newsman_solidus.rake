# frozen_string_literal: true

namespace :newsman do
  namespace :solidus do
    desc "Send the completed orders to NewsMAN remarketing: [SINCE=2025-01-01] [LIST_ID=12345] [PER_CALL=1000]"
    task orders: :environment do
      result = Newsman::Solidus::Tasks.orders(since: ENV.fetch("SINCE", nil), list_id: ENV.fetch("LIST_ID", nil),
                                              orders_per_call: Integer(ENV.fetch("PER_CALL", "1000")))
      abort "NewsMAN did not take every order: see above." unless result["failed"].empty?
    end
  end
end
