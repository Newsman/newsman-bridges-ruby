# frozen_string_literal: true

require "bigdecimal"

module Newsman
  module Solidus
    # A Solidus order and its buyer in the shapes the SDK sends to NewsMAN.
    #
    #   order = Newsman::Solidus::Mapper.to_order(Spree::Order.find_by!(number: "R123456789"))
    #   Newsman::Rails::OrderSyncJob.perform_later(order)
    #
    # The methods only read the objects they are given. Load what they read in one go when
    # mapping many orders:
    #
    #   Spree::Order.complete.includes(Newsman::Solidus::Mapper::PRELOAD)
    module Mapper
      # What #to_order reads from the database, for +includes+.
      PRELOAD = [:bill_address, :ship_address, :shipments, :all_adjustments, { payments: :refunds },
                 { line_items: { variant: :product } }].freeze
      # The states of an order that are the status sent as they are.
      STATES_SENT_AS_THEY_ARE = %w[canceled returned awaiting_return].freeze

      module_function

      # A Solidus order as the SDK's order (Newsman::Order.create).
      #
      # What is read: the number, the buyer (the email of the order, which Solidus keeps for a
      # guest too, and the name of the billing or shipping address), the phone of the shipping
      # or billing address, one product per line at the price of one piece with tax and before
      # discounts, the promotions and the negative manual adjustments as the discount with the
      # promotion code, the positive manual adjustments as fees, the shipping cost with tax, the
      # total, the currency, the status (#status_of) and the time the order was completed (in
      # the time zone of the application).
      #
      # A product is sent with the id of its Solidus product; the SKU of the variant bought goes
      # in +variation_code+ (the variant id when it has no SKU), except for a product without
      # variants (the master variant), which has none.
      #
      # The result is a plain Hash: change it before it is sent when the store needs something
      # else (+order["status"] = "paid"+).
      #
      # @param order [Spree::Order]
      # @param use_sku [Boolean] send the SKU of the variant as the product id instead, with no
      #   variation code
      # @param status [String, nil] the status to send; default #status_of
      # @return [Hash{String => Object}]
      # @raise [Newsman::InvalidArgumentError] when the object is not a Solidus order, or the
      #   order has no email, total or product
      def to_order(order, use_sku: false, status: nil)
        number = text(order.try(:number))
        if number.empty? || !order.respond_to?(:line_items) || order.try(:total).nil?
          raise Newsman::InvalidArgumentError, "The object is not a Solidus order: pass a Spree::Order."
        end

        person = to_subscriber(order)
        discount, fees = adjustments(order)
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
        fields[:fees] = fees if fees.positive?
        code = coupon_codes(order).first
        if discount.positive? || code
          fields[:discount] = discount
          fields[:discount_code] = code
        end
        status = text(status || Newsman::Solidus.status_of(order))
        fields[:status] = status unless status.empty?
        completed = order.try(:completed_at)
        # The time the store shows: NewsMAN reads the text without a zone.
        fields[:created_at] = completed.in_time_zone if completed

        Newsman::Order.create(fields)
      end

      # The buyer of a Solidus order, or a user of the store, as a subscriber.
      #
      # For an order the email is the one the order was placed with; the name is the one of the
      # billing address, else of the shipping address. For a user it is the name of the user
      # (first_name / last_name, when the user class has them), else of its billing address.
      #
      # @param source [Spree::Order, Object] an order, or a user (+email+)
      # @return [Hash{Symbol => String}] +email:+, +firstname:+, +lastname:+: what
      #   SubscribeJob and the subscriber importer take. The email is "" when there is none.
      def to_subscriber(source)
        is_order = source.respond_to?(:number) && source.respond_to?(:line_items)
        email = text(source.try(:email))
        email = text(source.try(:user)&.email) if email.empty? && is_order
        firstname = is_order ? "" : text(source.try(:first_name) || source.try(:firstname))
        lastname = is_order ? "" : text(source.try(:last_name) || source.try(:lastname))
        if firstname.empty? && lastname.empty?
          %i[bill_address ship_address].each do |name|
            firstname, lastname = names_of(source.try(name))
            break unless firstname.empty? && lastname.empty?
          end
        end
        { email: email, firstname: firstname, lastname: lastname }
      end

      # The status of an order in Solidus's own words: "canceled", "returned" and
      # "awaiting_return" as the state of the order says; then "refunded" when money was
      # given back, "shipped" when every shipment left; else the state of the order
      # ("complete").
      #
      # @param order [Spree::Order]
      # @return [String]
      def status_of(order)
        state = text(order.try(:state))
        return state if STATES_SENT_AS_THEY_ARE.include?(state)
        return "refunded" if refunded?(order)
        return "shipped" if text(order.try(:shipment_state)) == "shipped"

        state
      end

      # The purchase event of the tracking script: the buyer, then the order and its products.
      #
      #   script = Newsman::Rails.tracking_script
      #   Newsman::Solidus::Mapper.purchase(script, order)
      #
      # @param script [Newsman::TrackingScript]
      # @param order [Spree::Order]
      # @param use_sku [Boolean] the product ids as #to_order sends them
      # @return [Newsman::TrackingScript] the script
      def purchase(script, order, use_sku: false)
        person = to_subscriber(order)
        script.currency(text(order.currency)) unless text(order.currency).empty?
        script.identify(person[:email], person[:firstname], person[:lastname]) unless person[:email].empty?
        products = order.line_items.filter_map do |line|
          sent = line(line, use_sku)
          next unless sent

          product = line.variant&.product
          item = { "id" => sent[:id].to_s, "name" => text(product&.name), "price" => sent[:price],
                   "quantity" => sent[:quantity] }
          category = text(product.try(:taxons)&.first&.name)
          item["category"] = category unless category.empty?
          item["variant"] = sent[:variation_code] unless sent[:variation_code].empty?
          item
        end
        script.purchase({ "id" => text(order.number), "revenue" => order.total, "tax" => order.try(:tax_total) || 0,
                          "shipping" => shipping(order) }, products)
      end

      # One product of the order; nil for a line that cannot be sent.
      def line(line, use_sku)
        quantity = line.quantity.to_i
        return nil if quantity <= 0

        variant = line.variant
        sku = text(variant&.sku)
        product_id = variant&.product_id
        if use_sku
          id = sku.empty? ? product_id : sku
          variation = ""
        else
          id = product_id || sku
          variation = if variant.nil? || variant.is_master?
                        ""
                      else
                        (sku.empty? ? variant.id.to_s : sku)
                      end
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

        taxed = decimal(line.try(:total_before_tax) || (decimal(line.amount) + decimal(line.try(:promo_total))))
        return price unless taxed.positive?

        (price * (1 + (tax / taxed))).round(2)
      end

      # The shipping cost with its added tax, before the shipping promotions (they are in the
      # discount).
      def shipping(order)
        added = Array(order.try(:shipments)).sum(BigDecimal(0)) { |shipment| decimal(shipment.additional_tax_total) }
        decimal(order.try(:shipment_total)) + added
      end

      # [discount, fees]: the promotions and the negative manual adjustments; the positive
      # manual adjustments. Taxes and cancellations are left out.
      def adjustments(order)
        discount = -decimal(order.try(:promo_total))
        fees = BigDecimal(0)
        Array(order.try(:all_adjustments)).each do |adjustment|
          next if adjustment.promotion? || adjustment.tax? || adjustment.cancellation?

          amount = decimal(adjustment.amount)
          amount.positive? ? fees += amount : discount -= amount
        end
        [discount.positive? ? discount : BigDecimal(0), fees]
      end

      # The promotion codes used on the order: the legacy promotions, then solidus_promotions.
      def coupon_codes(order)
        entries = []
        entries.concat(Array(order.order_promotions)) if order.respond_to?(:order_promotions)
        entries.concat(Array(order.solidus_order_promotions)) if order.respond_to?(:solidus_order_promotions)
        entries.filter_map { |entry| text(entry.try(:promotion_code)&.value).then { |code| code.empty? ? nil : code } }
      end

      def phone(order)
        found = text(order.try(:ship_address)&.phone)
        found.empty? ? text(order.try(:bill_address)&.phone) : found
      end

      def refunded?(order)
        Array(order.try(:payments)).any? { |payment| Array(payment.try(:refunds)).any? }
      end

      # The first and last name of an address: Solidus 3+ keeps one name.
      def names_of(address)
        return ["", ""] if address.nil?

        if address.respond_to?(:firstname) && address.respond_to?(:lastname)
          return [text(address.firstname), text(address.lastname)]
        end

        name = text(address.try(:name))
        return ["", ""] if name.empty?

        first, last = name.split(/[[:space:]]+/, 2)
        [text(first), text(last)]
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

      private_class_method :line, :unit_price, :adjustments, :coupon_codes, :phone, :refunded?, :names_of,
                           :decimal, :text
    end
  end
end
