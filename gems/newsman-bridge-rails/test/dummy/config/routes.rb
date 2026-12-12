# frozen_string_literal: true

Rails.application.routes.draw do
  newsman_webhook "/newsman/webhook"
  newsman_webhook "/hooks/second", as: :second_webhook, secret: "second-secret"

  get "/plain" => "pages#plain"
  get "/product" => "pages#product"
  get "/prepared" => "pages#prepared"
end
