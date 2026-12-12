# frozen_string_literal: true

module Newsman
  module Spree
    # The purchase event on the order confirmation page, for a storefront made of Rails views.
    # (Spree 6's own storefront is a Next.js application: it reports the purchase with the data
    # of Mapper.purchase_data, see the README.)
    module ViewHelper
      # The tracking script that reports the purchase of an order: the buyer (identify), then
      # the order and its products. Print it once, on the page shown right after the checkout:
      #
      #   <%= newsman_spree_purchase_script(@order) if flash[:order_completed] %>
      #
      # or with the partial of the bridge:
      #
      #   <%= render "newsman/spree/purchase", order: @order, always: true %>
      #
      # @param order [::Spree::Order]
      # @param pageview [Boolean] true to send the page view too, for a layout that prints no
      #   NewsMAN script of its own (+newsman_tracking_script+)
      # @return [ActiveSupport::SafeBuffer] the script element; empty when no remarketing id is
      #   set
      def newsman_spree_purchase_script(order, pageview: false)
        return "".html_safe if Newsman::Rails.blank?(Newsman::Rails.setting(:remarketing_id))

        script = Newsman::Rails.tracking_script
        script.without_pageview unless pageview
        Mapper.purchase(script, order, use_sku: Newsman::Spree.setting(:use_sku))
        newsman_tracking_script(script)
      end
    end
  end
end
