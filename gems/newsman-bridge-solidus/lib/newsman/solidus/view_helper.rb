# frozen_string_literal: true

module Newsman
  module Solidus
    # The purchase event on the order confirmation page.
    module ViewHelper
      # The tracking script that reports the purchase of an order: the buyer (identify), then
      # the order and its products. Print it once, on the page shown right after the checkout:
      #
      #   <%# app/views/orders/show.html.erb %>
      #   <%= newsman_solidus_purchase_script(@order) if order_just_completed?(@order) %>
      #
      # or with the partial of the bridge, which checks the flash Solidus sets after a checkout:
      #
      #   <%= render "newsman/solidus/purchase", order: @order %>
      #
      # @param order [Spree::Order]
      # @param pageview [Boolean] true to send the page view too, for a layout that prints no
      #   NewsMAN script of its own (+newsman_tracking_script+)
      # @return [ActiveSupport::SafeBuffer] the script element; empty when no remarketing id is
      #   set
      def newsman_solidus_purchase_script(order, pageview: false)
        return "".html_safe if Newsman::Rails.blank?(Newsman::Rails.setting(:remarketing_id))

        script = Newsman::Rails.tracking_script
        script.without_pageview unless pageview
        Mapper.purchase(script, order, use_sku: Newsman::Solidus.setting(:use_sku))
        newsman_tracking_script(script)
      end
    end
  end
end
