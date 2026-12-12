# frozen_string_literal: true

class PagesController < ActionController::Base
  def plain
    render inline: "<%= newsman_tracking_script %>"
  end

  def product
    render inline: <<~ERB
      <%= newsman_tracking_script do |script|
            script.view_product({ "id" => "S-003", "name" => "Elkton Jacket", "price" => "249" })
          end %>
    ERB
  end

  def prepared
    @script = Newsman::Rails.tracking_script.identify("john@example.org", "John")
    render inline: "<%= newsman_tracking_script(@script) %>"
  end
end
