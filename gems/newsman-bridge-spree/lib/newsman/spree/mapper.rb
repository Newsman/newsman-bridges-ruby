# frozen_string_literal: true

require "bigdecimal"

module Newsman
  module Spree
    # A Spree 6 order and its buyer in the shapes the SDK sends to NewsMAN.
    #
    #   order = Newsman::Spree::Mapper.to_order(::Spree::Order.find_by!(number: "R1001"))
    #   Newsman::Rails::OrderSyncJob.perform_later(order)
    #
    # The methods only read the objects they are given. Load what they read in one go when
    # mapping many orders:
    #
    #   ::Spree::Order.complete.includes(Newsman::Spree::Mapper::PRELOAD)
    module Mapper
      # What #to_order reads from the database, for +includes+.
      PRELOAD = [:customer, :bill_address, :ship_address, :fulfillments, :discounts,
                 { line_items: { variant: :product } }].freeze
      # The payment statuses that are the status sent as they are.
      PAYMENT_STATUSES_SENT = %w[refunded partially_refunded voided].freeze
      # The fulfillment statuses that are the status sent as they are.
      FULFILLMENT_STATUSES_SENT = %w[delivered fulfilled shipped].freeze

      module_function

      # A Spree order as the SDK's order (Newsman::Order.create).
      #
      # What is read: the number, the buyer (the email of the order, the name of the customer,
      # else of the billing or shipping address), the phone of the shipping or billing address,
      # one product per line at the price of one piece with tax and before discounts, the
      # discounts with the coupon code, the delivery cost with its added tax, the fees, the
      # total, the currency, the status (#status_of) and the time the order was placed (in the
      # time zone of the application).
      #
      # A product is sent with the id the Store API gives it ("prod_..."); the SKU of the variant
      # bought goes in +variation_code+ (the variant's id when it has no SKU).
      #
      # The result is a plain Hash: change it before it is sent when the store needs something
      # else (+order["status"] = "paid"+).
      #
      # @param order [::Spree::Order]
      # @param use_sku [Boolean] send the SKU of the variant as the product id instead, with no
      #   variation code
      # @param status [String, nil] the status to send; default #status_of
      # @return [Hash{String => Object}]
      # @raise [Newsman::InvalidArgumentError] when the object is not a Spree order, or the
      #   order has no email, total or product
      def to_order(order, use_sku: false, status: nil)
        number = text(order.try(:number))
        if number.empty? || !order.respond_to?(:line_items) || order.try(:total).nil?
          raise Newsman::InvalidArgumentError, "The object is not a Spree order: pass a Spree::Order."
        end

        person = to_subscriber(order)
        fields = {
          order_no: number,
          email: person[:email],
          firstname: person[:firstname],
          lastname: person[:lastname],
          phone: phone(order),
          shipping: shipping(order),
          total: order.total,
          currency: text(order.currency),
          products: order.line_items.filter_map { |line| line(line, use_sku) }
        }
        fees = decimal(order.try(:fee_total))
        fields[:fees] = fees if fees.positive?
        discount = discount(order)
        code = coupon_code(order)
        if discount.positive? || code
          fields[:discount] = discount
          fields[:discount_code] = code
        end
        status = text(status || Newsman::Spree.status_of(order))
        fields[:status] = status unless status.empty?
        placed = order.try(:completed_at)
        # The time the store shows: NewsMAN reads the text without a zone.
        fields[:created_at] = placed.in_time_zone if placed

        Newsman::Order.create(fields)
      end

      # The buyer of a Spree order, or a customer, as a subscriber.
      #
      # For an order the email is the one the order was placed with; the name is the one of the
      # customer, else of the billing address, else of the shipping address.
      #
      # @param source [::Spree::Order, ::Spree::Customer, Object] an order, or anything with an
      #   email (and first_name, last_name)
      # @return [Hash{Symbol => String}] +email:+, +firstname:+, +lastname:+: what SubscribeJob and
      #   the subscriber importer take. The email is "" when there is none.
      def to_subscriber(source)
        is_order = source.respond_to?(:number) && source.respond_to?(:line_items)
        person = is_order ? source.try(:customer) : source
        email = text(source.try(:email))
        email = text(person.try(:email)) if email.empty?
        firstname = text(person.try(:first_name))
        lastname = text(person.try(:last_name))
        if is_order && firstname.empty? && lastname.empty?
          %i[bill_address ship_address].each do |name|
            address = source.try(name)
            firstname = text(address.try(:first_name))
            lastname = text(address.try(:last_name))
            break unless firstname.empty? && lastname.empty?
          end
        end
        { email: email, firstname: firstname, lastname: lastname }
      end

      # The status of an order in Spree's own words: "canceled"; then the payment status when
      # money went back ("refunded", "partially_refunded", "voided"); then the fulfillment
      # status once the goods left ("fulfilled", "delivered"); "paid" when it is paid; else the
      # status of the order ("placed").
      #
      # @param order [::Spree::Order]
      # @return [String]
      def status_of(order)
        status = text(order.try(:status))
        return "canceled" if status == "canceled"

        payment = text(order.try(:payment_status))
        return payment if PAYMENT_STATUSES_SENT.include?(payment)

        fulfillment = text(order.try(:fulfillment_status))
        return fulfillment if FULFILLMENT_STATUSES_SENT.include?(fulfillment)
        return "paid" if payment == "paid"

        status
      end

      # The purchase as the tracking script reports it: the order and its products. For a
      # storefront that is not made by Rails views (the Next.js storefront of Spree 6), hand it
      # to the page as JSON and report it there with NewsMAN's script (+ec:addProduct+ for each
      # product, then +ec:setAction "purchase"+).
      #
      # @param order [::Spree::Order]
      # @param use_sku [Boolean] the product ids as #to_order sends them
      # @return [Hash{String => Object}] "order" (id, revenue, tax, shipping), "products" (id,
      #   name, category, price, quantity, variant), "customer" (email, first_name, last_name),
      #   "currency"
      def purchase_data(order, use_sku: false)
        person = to_subscriber(order)
        products = order.line_items.filter_map do |line|
          sent = line(line, use_sku)
          next unless sent

          product = line.variant&.product
          item = { "id" => sent[:id].to_s, "name" => text(product&.name), "price" => sent[:price],
                   "quantity" => sent[:quantity] }
          category = text(product.try(:categories)&.first&.name)
          item["category"] = category unless category.empty?
          item["variant"] = sent[:variation_code] unless sent[:variation_code].empty?
          item
        end
        {
          "order" => { "id" => text(order.number), "revenue" => order.total,
                       "tax" => decimal(order.try(:additional_tax_total)) + decimal(order.try(:included_tax_total)),
                       "shipping" => shipping(order) },
          "products" => products,
          "customer" => { "email" => person[:email], "first_name" => person[:firstname],
                          "last_name" => person[:lastname] },
          "currency" => text(order.currency)
        }
      end

      # The purchase event of the tracking script: the buyer, then the order and its products.
      #
      #   Newsman::Spree::Mapper.purchase(Newsman::Rails.tracking_script, order)
      #
      # @param script [Newsman::TrackingScript]
      # @param order [::Spree::Order]
      # @param use_sku [Boolean] the product ids as #to_order sends them
      # @return [Newsman::TrackingScript] the script
      def purchase(script, order, use_sku: false)
        data = purchase_data(order, use_sku: use_sku)
        script.currency(data["currency"]) unless data["currency"].empty?
        customer = data["customer"]
        unless customer["email"].empty?
          script.identify(customer["email"], customer["first_name"], customer["last_name"])
        end
        script.purchase(data["order"], data["products"])
      end

      # The delivery cost with its added tax, before the delivery promotions (they are in the
      # discount).
      #
      # @param order [::Spree::Order]
      # @return [BigDecimal]
      def shipping(order)
        added = Array(order.try(:fulfillments)).sum(BigDecimal(0)) do |fulfillment|
          decimal(fulfillment.try(:additional_tax_total))
        end
        decimal(order.try(:delivery_total)) + added
      end

      # One product of the order; nil for a line that cannot be sent.
      def line(line, use_sku)
        quantity = line.quantity.to_i
        return nil if quantity <= 0

        variant = line.variant
        sku = text(variant&.sku)
        if use_sku
          id = sku.empty? ? variant&.product.try(:prefixed_id) : sku
          variation = ""
        else
          id = variant&.product.try(:prefixed_id) || variant&.product_id
          variation = sku.empty? ? text(variant.try(:prefixed_id)) : sku
        end
        return nil if id.nil? || id.to_s.empty?

        { id: id.to_s, quantity: quantity, price: unit_price(line), variation_code: variation }
      end

      # The price of one piece with tax and before discounts. An added tax (sales tax) is spread
      # over the price at the rate the line was taxed; an included tax (VAT) is in the price.
      def unit_price(line)
        price = decimal(line.price)
        tax = decimal(line.try(:additional_tax_total))
        return price unless tax.positive?

        taxed = decimal(line.try(:taxable_amount) || line.try(:pre_tax_amount))
        return price unless taxed.positive?

        (price * (1 + (tax / taxed))).round(2)
      end

      # What the discounts took off: the discounts of the order (promotions, coupon codes,
      # manual ones), as a positive amount.
      def discount(order)
        rows = order.respond_to?(:discounts) ? Array(order.discounts) : []
        amount = if rows.empty?
                   decimal(order.try(:discount_total))
                 else
                   rows.sum(BigDecimal(0)) do |row|
                     decimal(row.amount)
                   end
                 end
        amount = amount.abs
        amount.positive? ? amount : BigDecimal(0)
      end

      # The coupon code of the order: the one typed at checkout, else the code of a discount.
      def coupon_code(order)
        code = text(order.try(:coupon_code))
        return code unless code.empty?

        rows = order.respond_to?(:discounts) ? Array(order.discounts) : []
        found = rows.map { |row| text(row.try(:code)) }.reject(&:empty?).first
        found.nil? || found.empty? ? nil : found
      end

      def phone(order)
        found = text(order.try(:ship_address)&.phone)
        found.empty? ? text(order.try(:bill_address)&.phone) : found
      end

      def decimal(value)
        case value
        when nil then BigDecimal(0)
        when BigDecimal then value
        when Integer then BigDecimal(value)
        else BigDecimal(value.to_s)
        end
      end

      def text(value) = value.nil? ? "" : value.to_s.strip

      private_class_method :line, :unit_price, :discount, :coupon_code, :phone, :decimal, :text
    end
  end
end
