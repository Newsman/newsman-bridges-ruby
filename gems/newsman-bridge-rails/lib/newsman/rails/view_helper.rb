# frozen_string_literal: true

module Newsman
  module Rails
    # The view helper of the tracking script (NewsMAN Remarketing).
    module ViewHelper
      # The tracking script element, with the Content Security Policy nonce of the request when
      # the application uses nonces. Put it before the closing body tag of the layout.
      #
      #   <%= newsman_tracking_script %>
      #
      #   <%# a page that reports more than the page view %>
      #   <%= newsman_tracking_script do |script|
      #         script.view_product({ "id" => @product.sku, "name" => @product.name, "price" => @product.price })
      #       end %>
      #
      #   <%# a script the controller prepared: @script = Newsman::Rails.tracking_script.purchase(...) %>
      #   <%= newsman_tracking_script(@script) %>
      #
      # @param script [Newsman::TrackingScript, nil] a prepared script; default one for
      #   +config.newsman.remarketing_id+
      # @yieldparam script [Newsman::TrackingScript] to add the events of the page
      # @return [ActiveSupport::SafeBuffer] the script element; empty when no script is given and
      #   no remarketing id is set
      # @raise [ConfigurationError] when a block is given and no remarketing id is set
      def newsman_tracking_script(script = nil)
        if script.nil?
          return "".html_safe if !block_given? && Newsman::Rails.blank?(Newsman::Rails.setting(:remarketing_id))

          script = Newsman::Rails.tracking_script
        elsif !script.is_a?(Newsman::TrackingScript)
          raise Newsman::InvalidArgumentError, "newsman_tracking_script takes a Newsman::TrackingScript, or nothing."
        end
        yield script if block_given?
        nonce = respond_to?(:content_security_policy_nonce) ? content_security_policy_nonce : nil
        script.nonce(nonce.to_s) unless Newsman::Rails.blank?(nonce)
        # The script encodes every value it prints for use inside a script element.
        script.render.html_safe
      end
    end
  end
end
